using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Asks;
using Hally.Api.Features.Notifications;
using Hally.Domain.ChildMode;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.ChildMode;

/// <param name="Seconds">Today's foreground time in this app on the device.</param>
public record AppReport(string Package, string? Label, int Seconds);

public record AppsReportRequest(IReadOnlyList<AppReport>? Apps);

/// <param name="Id">The device's own id for the app (it never learns the bundle id).</param>
/// <param name="Rule">Only when a parent just decided it on the device; otherwise the parents' last choice stays.</param>
public record NamedAppReport(string Id, string Label, int Seconds, string? Rule = null);

public record NamedAppsRequest(IReadOnlyList<NamedAppReport>? Apps);

/// <summary>What the device enforces for one app (only apps that are not simply allowed).</summary>
public record AppRuleDto(string Package, string Rule);

/// <summary>The device's site filter: <see cref="Safe"/> = harmful sites blocked and safe search on; with
/// <see cref="AllowListOnly"/> only <see cref="Allowed"/> (and what the phone itself needs) opens.</summary>
public record WebRulesDto(bool Safe, bool AllowListOnly, IReadOnlyList<string> Blocked, IReadOnlyList<string> Allowed);

public record ChildAppsRulesDto(IReadOnlyList<AppRuleDto> Rules, WebRulesDto? Web = null);

public record ChildAppDto(string Package, string Label, string Rule, bool Pending, int TodaySeconds, DateTimeOffset LastSeenAt);

public record AppRuleRequest(string? Rule);

public record AppAskRequest(string? Package);

public class AppsReportRequestValidator : AbstractValidator<AppsReportRequest>
{
    public AppsReportRequestValidator()
    {
        RuleFor(x => x.Apps).NotNull().Must(a => a!.Count <= ChildApp.MaxPerReport);
        RuleForEach(x => x.Apps).ChildRules(a =>
        {
            a.RuleFor(x => x.Package).NotEmpty().MaximumLength(ChildApp.MaxPackageLength);
            a.RuleFor(x => x.Label).MaximumLength(200);
            a.RuleFor(x => x.Seconds).InclusiveBetween(0, 24 * 3600);
        });
    }
}

public class NamedAppsRequestValidator : AbstractValidator<NamedAppsRequest>
{
    public NamedAppsRequestValidator()
    {
        RuleFor(x => x.Apps).NotNull().Must(a => a!.Count <= ChildApp.MaxNamed);
        RuleForEach(x => x.Apps).ChildRules(a =>
        {
            a.RuleFor(x => x.Id).NotEmpty().MaximumLength(ChildApp.MaxNamedIdLength).Matches("^[A-Za-z0-9]+$");
            a.RuleFor(x => x.Label).NotEmpty().MaximumLength(200);
            a.RuleFor(x => x.Seconds).InclusiveBetween(0, 24 * 3600);
            a.RuleFor(x => x.Rule).IsEnumName(typeof(AppRule), caseSensitive: false).When(x => x.Rule is not null);
        });
    }
}

public class AppRuleRequestValidator : AbstractValidator<AppRuleRequest>
{
    public AppRuleRequestValidator() => RuleFor(x => x.Rule).NotEmpty().IsEnumName(typeof(AppRule), caseSensitive: false);
}

public class AppAskRequestValidator : AbstractValidator<AppAskRequest>
{
    public AppAskRequestValidator() => RuleFor(x => x.Package).NotEmpty().MaximumLength(ChildApp.MaxPackageLength);
}

/// <summary>
/// App control on a child's devices: the device reports its launcher apps and today's time in each, and gets back the
/// apps it must block or must not count. Apps found at the first report are allowed; later installs wait blocked
/// until a parent decides, and the parents hear about them once.
/// </summary>
public class ChildAppService(HallyDbContext db, NotificationPublisher publisher, ChildDevicePush devicePush, Billing.EntitlementService entitlements,
    TimeProvider clock, ILogger<ChildAppService> logger)
{
    public async Task<ChildAppsRulesDto> ReportAsync(Guid familyId, Guid childId, IReadOnlyList<AppReport> reports, CancellationToken ct)
    {
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, tz);
        // An iPad's named apps (ReportNamedAsync) are not this device's.
        var apps = await db.ChildApps.Where(a => a.ChildId == childId && !a.Package.StartsWith(ChildApp.IosPrefix)).ToListAsync(ct);
        var first = apps.Count == 0;
        // Plus: a new install stays closed until a parent decides. Free: it opens like the apps found at pairing.
        var strict = (await entitlements.CurrentLimitsAsync(familyId, ct)).StrictDeviceControl;
        var reported = reports.Where(r => !string.IsNullOrWhiteSpace(r.Package))
            .Where(r => !r.Package.Trim().StartsWith(ChildApp.IosPrefix, StringComparison.Ordinal))
            .GroupBy(r => r.Package.Trim()).Select(g => g.First()).ToList();
        var added = new List<ChildApp>();
        foreach (var r in reported)
        {
            var app = apps.FirstOrDefault(a => a.Package == r.Package.Trim());
            if (app is null)
            {
                app = new ChildApp(familyId, childId, r.Package, r.Label, first || !strict, now);
                db.ChildApps.Add(app);
                apps.Add(app);
                added.Add(app);
            }

            app.Seen(r.Label, today, r.Seconds, now);
        }

        // Uninstalled apps leave the list (a reinstall comes back blocked until a parent decides).
        if (reported.Count > 0)
        {
            var names = reported.Select(r => r.Package.Trim()).ToHashSet();
            foreach (var gone in apps.Where(a => !names.Contains(a.Package)).ToList())
            {
                db.ChildApps.Remove(gone);
                apps.Remove(gone);
            }
        }

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            // Two reports raced to add the same app; the next report settles it.
            db.ChangeTracker.Clear();
            return await RulesAsync(childId, ct);
        }

        if (added.Count > 0 && !first && strict)
        {
            await NotifyInstalledAsync(familyId, childId, added, ct);
        }

        return await RulesAsync(childId, apps, ct);
    }

    /// <summary>
    /// The apps a parent picked and named on this iPad or iPhone: the whole list each time, so an app taken off there
    /// leaves the parents' list too. The parent chose them, so nothing waits for a decision and nobody is notified.
    /// Returns this device's rules by its own ids.
    /// </summary>
    public async Task<ChildAppsRulesDto> ReportNamedAsync(Guid familyId, Guid childId, Guid deviceId, IReadOnlyList<NamedAppReport> reports, CancellationToken ct)
    {
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, tz);
        var prefix = ChildApp.IosDevicePrefix(deviceId);
        var apps = await db.ChildApps.Where(a => a.ChildId == childId && a.Package.StartsWith(prefix)).ToListAsync(ct);
        var reported = reports.GroupBy(r => prefix + r.Id).ToDictionary(g => g.Key, g => g.First());
        foreach (var (package, r) in reported)
        {
            var app = apps.FirstOrDefault(a => a.Package == package);
            if (app is null)
            {
                app = new ChildApp(familyId, childId, package, r.Label, firstReport: true, now);
                db.ChildApps.Add(app);
                apps.Add(app);
            }

            if (r.Rule is not null)
            {
                app.Decide(Enum.Parse<AppRule>(r.Rule, true));
            }

            app.Seen(r.Label, today, r.Seconds, now);
        }

        foreach (var gone in apps.Where(a => !reported.ContainsKey(a.Package)).ToList())
        {
            db.ChildApps.Remove(gone);
            apps.Remove(gone);
        }

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            // The app and its extension reported at the same moment; the other report settled it.
            db.ChangeTracker.Clear();
            apps = await db.ChildApps.AsNoTracking().Where(a => a.ChildId == childId && a.Package.StartsWith(prefix)).ToListAsync(ct);
        }

        var rules = await RulesAsync(childId, apps, ct);
        return rules with { Rules = rules.Rules.Select(r => r with { Package = r.Package[prefix.Length..] }).ToList() };
    }

    /// <summary>An unpaired iPad's named apps leave the parents' list.</summary>
    public Task ForgetDeviceAsync(Guid childId, Guid deviceId, CancellationToken ct)
    {
        var prefix = ChildApp.IosDevicePrefix(deviceId);
        return db.ChildApps.Where(a => a.ChildId == childId && a.Package.StartsWith(prefix)).ExecuteDeleteAsync(ct);
    }

    public async Task<ChildAppsRulesDto> RulesAsync(Guid childId, CancellationToken ct) =>
        await RulesAsync(childId, await db.ChildApps.AsNoTracking().Where(a => a.ChildId == childId && !a.Package.StartsWith(ChildApp.IosPrefix)).ToListAsync(ct), ct);

    private async Task<ChildAppsRulesDto> RulesAsync(Guid childId, IEnumerable<ChildApp> apps, CancellationToken ct)
    {
        var child = await db.Children.AsNoTracking().Where(c => c.Id == childId).Select(c => new { c.WebFilterSafe, c.WebAllowListOnly }).FirstAsync(ct);
        var sites = await db.ChildSites.AsNoTracking().Where(s => s.ChildId == childId).OrderBy(s => s.Domain).Select(s => new { s.Domain, s.Allowed }).ToListAsync(ct);
        var web = new WebRulesDto(child.WebFilterSafe, child.WebAllowListOnly,
            sites.Where(s => !s.Allowed).Select(s => s.Domain).ToList(), sites.Where(s => s.Allowed).Select(s => s.Domain).ToList());
        return new(apps.Where(a => a.Rule != AppRule.Allowed).OrderBy(a => a.Package).Select(a => new AppRuleDto(a.Package, a.Rule.ToString())).ToList(), web);
    }

    public async Task<IReadOnlyList<ChildAppDto>> ListAsync(Guid familyId, Guid childId, CancellationToken ct)
    {
        if (!await db.Children.AnyAsync(c => c.Id == childId && c.FamilyId == familyId, ct))
        {
            throw new NotFoundException("child.not_found", "Child not found.");
        }

        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), tz);
        var apps = await db.ChildApps.AsNoTracking().Where(a => a.FamilyId == familyId && a.ChildId == childId).ToListAsync(ct);
        // Waiting decisions first, then the most used today, then by name.
        return apps.OrderByDescending(a => a.Pending).ThenByDescending(a => a.SecondsOn(today)).ThenBy(a => a.Label, StringComparer.CurrentCultureIgnoreCase)
            .Select(a => new ChildAppDto(a.Package, a.Label, a.Rule.ToString(), a.Pending, a.SecondsOn(today), a.LastSeenAt)).ToList();
    }

    public async Task<IReadOnlyList<ChildAppDto>> SetRuleAsync(Guid familyId, Guid childId, string package, AppRule rule, Guid userId, CancellationToken ct)
    {
        var app = await db.ChildApps.FirstOrDefaultAsync(a => a.FamilyId == familyId && a.ChildId == childId && a.Package == package, ct)
                  ?? throw new NotFoundException("app.not_found", "App not found.");
        if (rule == AppRule.Blocked && app.Rule != AppRule.Blocked)
        {
            var blocked = await db.ChildApps.CountAsync(a => a.ChildId == childId && a.Rule == AppRule.Blocked && !a.Pending, ct);
            await entitlements.EnsureCanBlockAppAsync(familyId, blocked, ct);
        }

        var changed = app.Rule != rule;
        app.Decide(rule);
        await db.SaveChangesAsync(ct);
        if (changed)
        {
            var parent = await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => u.DisplayName).FirstOrDefaultAsync(ct) ?? "";
            await devicePush.SendAsync(familyId, childId, lang => (Texts.Get(lang, $"child.app.{rule.ToString().ToLowerInvariant()}.title", ("app", app.Label)),
                Texts.Get(lang, $"child.app.{rule.ToString().ToLowerInvariant()}.body", ("parent", parent), ("app", app.Label))), ct);
        }

        return await ListAsync(familyId, childId, ct);
    }

    /// <summary>The label to show for an app of this child (the package when the device never reported it).</summary>
    public async Task<string?> LabelAsync(Guid childId, string package, CancellationToken ct) =>
        await db.ChildApps.AsNoTracking().Where(a => a.ChildId == childId && a.Package == package).Select(a => a.Label).FirstOrDefaultAsync(ct);

    /// <summary>One note per parent and new app ("Ela'nın tabletine yeni uygulama: Roblox"). Best effort.</summary>
    private async Task NotifyInstalledAsync(Guid familyId, Guid childId, IReadOnlyList<ChildApp> apps, CancellationToken ct)
    {
        try
        {
            var name = await db.Children.AsNoTracking().Where(c => c.Id == childId).Select(c => c.FirstName).FirstAsync(ct);
            var parents = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct);
            var any = false;
            foreach (var p in parents)
            {
                var lang = Locales.Normalize(p.Locale);
                var (title, body) = apps.Count == 1
                    ? (Texts.Get(lang, "child.app.installed.title", ("name", name), ("app", apps[0].Label)), Texts.Get(lang, "child.app.installed.body"))
                    : (Texts.Get(lang, "child.app.installedMany.title", ("name", name), ("count", apps.Count)),
                        Texts.Get(lang, "child.app.installedMany.body", ("apps", string.Join(", ", apps.Select(a => a.Label)))));
                var key = $"app:{childId:N}:{CryptoKey(apps)}:{p.Id:N}";
                any |= await publisher.AddAsync(p.Id, familyId, NotificationKind.ChildAppInstalled, title, body, null, childId, key, ct);
            }

            if (any)
            {
                await db.SaveChangesAsync(ct);
                await publisher.FlushPushAsync(ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "New app notification failed");
        }
    }

    /// <summary>Same new apps, same key (a reinstall is a new row, so it tells again).</summary>
    private static string CryptoKey(IEnumerable<ChildApp> apps) => Crypto.Sha256(string.Join(",", apps.Select(a => a.Id)))[..16];
}

/// <summary>Parents decide per app on a child's devices.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/children/{childId:guid}/apps")]
public class ChildAppsController(ChildAppService apps) : ControllerBase
{
    [HttpGet]
    public Task<IReadOnlyList<ChildAppDto>> List(Guid familyId, Guid childId, CancellationToken ct) => apps.ListAsync(familyId, childId, ct);

    /// <summary>Allowed, Blocked or Free. The child's device gets a note and applies it at its next check (30 s).</summary>
    [HttpPut("{package}")]
    public Task<IReadOnlyList<ChildAppDto>> Set(Guid familyId, Guid childId, string package, AppRuleRequest request, CancellationToken ct) =>
        apps.SetRuleAsync(familyId, childId, package, Enum.Parse<AppRule>(request.Rule!, true), User.UserId(), ct);
}

/// <summary>The child's device: report apps, get rules, ask for a blocked app.</summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.ChildOnlyPolicy)]
[Route("api/v1/child/apps")]
public class ChildDeviceAppsController(ChildAppService apps, AskService asks) : ControllerBase
{
    [HttpPost]
    public Task<ChildAppsRulesDto> Report(AppsReportRequest request, CancellationToken ct) =>
        apps.ReportAsync(User.ChildFamilyId(), User.ChildId(), request.Apps!, ct);

    /// <summary>iPad/iPhone: the apps a parent picked and named there, with today's time in each.</summary>
    [HttpPost("named")]
    public Task<ChildAppsRulesDto> ReportNamed(NamedAppsRequest request, CancellationToken ct) =>
        apps.ReportNamedAsync(User.ChildFamilyId(), User.ChildId(), User.ChildDeviceId(), request.Apps!, ct);

    [HttpGet]
    public Task<ChildAppsRulesDto> Rules(CancellationToken ct) => apps.RulesAsync(User.ChildId(), ct);

    /// <summary>"Açılmasını iste": a request the parents answer with Evet/Hayır; a yes allows the app.</summary>
    [HttpPost("ask")]
    public async Task<IActionResult> Ask(AppAskRequest request, CancellationToken ct)
    {
        var package = request.Package!.Trim();
        var label = await apps.LabelAsync(User.ChildId(), package, ct) ?? throw new NotFoundException("app.not_found", "App not found.");
        await asks.AppAsync(User.ChildFamilyId(), User.ChildId(), package, label, ct);
        return NoContent();
    }
}
