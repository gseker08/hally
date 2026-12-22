using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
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

public record ChildSiteDto(Guid Id, string Domain, bool Allowed);

public record WebSettingsDto(bool Safe, bool AllowListOnly, IReadOnlyList<ChildSiteDto> Sites);

public record WebSettingsRequest(bool Safe, bool AllowListOnly);

public record SiteRequest(string? Domain, bool Allowed);

/// <param name="What">Which protection was turned off on the device: <c>web</c> (the site filter) or <c>admin</c>
/// (the uninstall protection).</param>
public record ProtectionOffRequest(string? What);

public record PinCheckRequest(string? Pin);

/// <param name="IsSet">Whether the family already has a parent PIN.</param>
public record ChildPinStateDto(bool IsSet);

public class SiteRequestValidator : AbstractValidator<SiteRequest>
{
    public SiteRequestValidator() => RuleFor(x => x.Domain).NotEmpty().MaximumLength(500);
}

public class ProtectionOffRequestValidator : AbstractValidator<ProtectionOffRequest>
{
    public ProtectionOffRequestValidator() => RuleFor(x => x.What).Must(w => w is "web" or "admin");
}

public class PinCheckRequestValidator : AbstractValidator<PinCheckRequest>
{
    public PinCheckRequestValidator() => RuleFor(x => x.Pin).NotEmpty().Matches("^[0-9]{4}$");
}

/// <summary>
/// The site filter on a child's devices. The filter runs on the device (a local VPN that only answers name lookups),
/// so visited sites never reach the server; the server only keeps the parents' settings and lists.
/// </summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/children/{childId:guid}/web")]
public class ChildWebController(HallyDbContext db, Billing.EntitlementService entitlements, TimeProvider clock) : ControllerBase
{
    [HttpGet]
    public async Task<WebSettingsDto> Get(Guid familyId, Guid childId, CancellationToken ct)
    {
        var child = await ChildAsync(familyId, childId, ct);
        var sites = await db.ChildSites.AsNoTracking().Where(s => s.ChildId == childId).OrderBy(s => s.Domain)
            .Select(s => new ChildSiteDto(s.Id, s.Domain, s.Allowed)).ToListAsync(ct);
        return new WebSettingsDto(child.WebFilterSafe, child.WebAllowListOnly, sites);
    }

    [HttpPut]
    public async Task<WebSettingsDto> Set(Guid familyId, Guid childId, WebSettingsRequest request, CancellationToken ct)
    {
        var child = await ChildAsync(familyId, childId, ct);
        if (request.AllowListOnly && !child.WebAllowListOnly)
        {
            await entitlements.EnsureFeatureAsync(familyId, Billing.PaywallTriggers.AllowListOnly, ct);
        }

        child.SetWebFilter(request.Safe, request.AllowListOnly);
        await db.SaveChangesAsync(ct);
        return await Get(familyId, childId, ct);
    }

    /// <summary>Blocks a site, or puts it on the allow list. The same site again changes which list it is on.</summary>
    [HttpPost("sites")]
    public async Task<WebSettingsDto> Add(Guid familyId, Guid childId, SiteRequest request, CancellationToken ct)
    {
        await ChildAsync(familyId, childId, ct);
        var domain = ChildSite.Normalize(request.Domain) ?? throw new DomainException("site.domain_invalid", "Enter a site like youtube.com.");
        var site = await db.ChildSites.FirstOrDefaultAsync(s => s.ChildId == childId && s.Domain == domain, ct);
        if (!request.Allowed && site is not { Allowed: false })
        {
            // The harmful-site filter is always on; the parents' own block list is what the plan counts.
            await entitlements.EnsureCanBlockSiteAsync(familyId, await db.ChildSites.CountAsync(s => s.ChildId == childId && !s.Allowed, ct), ct);
        }

        if (site is null)
        {
            if (await db.ChildSites.CountAsync(s => s.ChildId == childId, ct) >= ChildSite.MaxPerChild)
            {
                throw new DomainException("site.too_many", $"At most {ChildSite.MaxPerChild} sites.");
            }

            db.ChildSites.Add(new ChildSite(familyId, childId, domain, request.Allowed, clock.GetUtcNow()));
        }
        else
        {
            site.Set(request.Allowed);
        }

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            // The other parent added the same site at the same moment.
            db.ChangeTracker.Clear();
        }

        return await Get(familyId, childId, ct);
    }

    [HttpDelete("sites/{siteId:guid}")]
    public async Task<WebSettingsDto> Remove(Guid familyId, Guid childId, Guid siteId, CancellationToken ct)
    {
        await db.ChildSites.Where(s => s.Id == siteId && s.ChildId == childId && s.FamilyId == familyId).ExecuteDeleteAsync(ct);
        return await Get(familyId, childId, ct);
    }

    private async Task<Child> ChildAsync(Guid familyId, Guid childId, CancellationToken ct) =>
        await db.Children.FirstOrDefaultAsync(c => c.FamilyId == familyId && c.Id == childId, ct)
        ?? throw new NotFoundException("child.not_found", "Child not found.");
}

/// <summary>The child's device: settings guarded by the parents' PIN, and protections turned off.</summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.ChildOnlyPolicy)]
[Route("api/v1/child")]
public class ChildProtectionController(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock, ILogger<ChildProtectionController> logger) : ControllerBase
{
    /// <summary>
    /// The phone's Settings are covered in child mode; a parent types the family's exit PIN on the device to open them
    /// for a few minutes. Wrong PINs count with the exit PIN's (five, then 15 minutes). 422 <c>child.exit_no_pin</c>,
    /// <c>child.exit_pin_wrong</c> (with <c>triesLeft</c>) or <c>child.exit_blocked</c>.
    /// </summary>
    [HttpPost("pin-check")]
    public async Task<IActionResult> PinCheck(PinCheckRequest request, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var device = await db.ChildDevices.FirstAsync(d => d.Id == User.ChildDeviceId(), ct);
        if (device.ExitBlocked(now))
        {
            throw new DomainException("child.exit_blocked", "Too many wrong PINs. Try again in 15 minutes.");
        }

        var pinHash = await db.Families.AsNoTracking().Where(f => f.Id == device.FamilyId).Select(f => f.ChildExitPinHash).FirstAsync(ct)
                      ?? throw new DomainException("child.exit_no_pin", "No parent PIN is set.");
        if (!Crypto.VerifyPin(request.Pin!, pinHash))
        {
            var left = device.ExitFailed(now);
            await db.SaveChangesAsync(ct);
            if (left == 0)
            {
                throw new DomainException("child.exit_blocked", "Too many wrong PINs. Try again in 15 minutes.");
            }

            throw new ExitPinWrongException(left);
        }

        return NoContent();
    }

    /// <summary>Whether a parent PIN exists, so an iPad knows if the first one has to be made on it.</summary>
    [HttpGet("pin")]
    public async Task<ChildPinStateDto> PinState(CancellationToken ct)
    {
        var familyId = User.ChildFamilyId();
        return new ChildPinStateDto(await db.Families.AsNoTracking().AnyAsync(f => f.Id == familyId && f.ChildExitPinHash != null, ct));
    }

    /// <summary>
    /// The family's first parent PIN, made on the child's iPad right after a parent approved Screen Time access with
    /// their Apple account (the app checks that; other devices are refused). An existing PIN is never replaced from a
    /// child's device: 422 <c>child.exit_pin_exists</c>.
    /// </summary>
    [HttpPost("pin")]
    public async Task<IActionResult> CreatePin(PinCheckRequest request, CancellationToken ct)
    {
        var device = await db.ChildDevices.AsNoTracking().FirstAsync(d => d.Id == User.ChildDeviceId(), ct);
        if (device.Platform != "ios")
        {
            throw new DomainException("child.pin_not_here", "Set the parent PIN on a parent's phone.");
        }

        var hash = Crypto.HashPin(request.Pin!);
        // One statement, so a PIN a parent sets at the same moment is never overwritten.
        var created = await db.Families.Where(f => f.Id == device.FamilyId && f.ChildExitPinHash == null)
            .ExecuteUpdateAsync(u => u.SetProperty(f => f.ChildExitPinHash, hash), ct);
        return created == 1 ? NoContent() : throw new DomainException("child.exit_pin_exists", "A parent PIN is already set.");
    }

    /// <summary>The device's site filter or uninstall protection was turned off: the parents hear about it (once a
    /// day per kind).</summary>
    [HttpPost("protection-off")]
    public async Task<IActionResult> ProtectionOff(ProtectionOffRequest request, CancellationToken ct)
    {
        var familyId = User.ChildFamilyId();
        var childId = User.ChildId();
        try
        {
            var family = await db.Families.AsNoTracking().FirstAsync(f => f.Id == familyId, ct);
            var day = FamilyTimeZone.LocalDate(clock.GetUtcNow(), family.TimeZoneId);
            var name = await db.Children.AsNoTracking().Where(c => c.Id == childId).Select(c => c.FirstName).FirstAsync(ct);
            var parents = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct);
            var any = false;
            foreach (var p in parents)
            {
                var lang = Locales.Normalize(p.Locale);
                any |= await publisher.AddAsync(p.Id, familyId, NotificationKind.ChildProtectionOff,
                    Texts.Get(lang, $"child.protection.{request.What}.title", ("name", name)), Texts.Get(lang, $"child.protection.{request.What}.body"),
                    null, childId, $"prot:{childId:N}:{request.What}:{day:yyyyMMdd}:{p.Id:N}", ct);
            }

            if (any)
            {
                await db.SaveChangesAsync(ct);
                await publisher.FlushPushAsync(ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Protection-off notification failed");
        }

        return NoContent();
    }
}
