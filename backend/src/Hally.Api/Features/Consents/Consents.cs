using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Domain.Privacy;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Filters;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Consents;

/// <summary>
/// 409 when a health record is written for a child or relative without a valid consent. The app opens the consent
/// sheet for <see cref="ChildId"/> (<c>health.consent_required</c>) or tells the parent the relative said no
/// (<c>health.consent_declined</c>), then retries.
/// </summary>
public class HealthConsentException(string code, Guid childId, string message) : Exception(message)
{
    public string Code { get; } = code;

    public Guid ChildId { get; } = childId;
}

/// <summary>Version strings of the consent texts the app shows; a record keeps the one the person saw.</summary>
public static class ConsentTexts
{
    public const string Current = "2026-12-07";
}

public static class HealthConsentGuard
{
    public static void Ensure(Child child)
    {
        if (child.HealthWritable)
        {
            return;
        }

        if (child.ConsentDeclinedAt is not null)
        {
            throw new HealthConsentException("health.consent_declined", child.Id, "This person did not agree to their health data being kept.");
        }

        throw new HealthConsentException("health.consent_required", child.Id, "Health records need consent first.");
    }

    public static async Task EnsureAsync(HallyDbContext db, Guid familyId, Guid childId, CancellationToken ct)
    {
        var child = await db.Children.AsNoTracking().FirstOrDefaultAsync(c => c.Id == childId && c.FamilyId == familyId, ct);
        if (child is not null)
        {
            // Unknown ids fall through to the endpoint's own 404.
            Ensure(child);
        }
    }

    /// <summary>Removes every health record of one person (medicines with doses, readings, ranges, health card,
    /// vaccines, growth, doctor visits with questions). Emergency contacts are not health data and stay.</summary>
    public static async Task DeleteHealthDataAsync(HallyDbContext db, Guid childId, CancellationToken ct)
    {
        await db.Medications.Where(m => m.ChildId == childId).ExecuteDeleteAsync(ct);
        await db.Measurements.Where(m => m.ChildId == childId).ExecuteDeleteAsync(ct);
        await db.MeasurementRanges.Where(m => m.ChildId == childId).ExecuteDeleteAsync(ct);
        await db.HealthProfiles.Where(m => m.ChildId == childId).ExecuteDeleteAsync(ct);
        await db.Vaccines.Where(m => m.ChildId == childId).ExecuteDeleteAsync(ct);
        await db.GrowthMeasurements.Where(m => m.ChildId == childId).ExecuteDeleteAsync(ct);
        await db.HealthAppointments.Where(m => m.ChildId == childId).ExecuteDeleteAsync(ct);
    }
}

/// <summary>On a controller whose route has <c>{familyId}</c> and <c>{childId}</c>: every POST and PUT needs a
/// valid health consent for that person. GET and DELETE stay open (seeing and removing is always allowed).</summary>
[AttributeUsage(AttributeTargets.Class | AttributeTargets.Method)]
public sealed class HealthWriteAttribute : Attribute, IAsyncActionFilter
{
    public async Task OnActionExecutionAsync(ActionExecutingContext context, ActionExecutionDelegate next)
    {
        var method = context.HttpContext.Request.Method;
        if (!context.ActionDescriptor.EndpointMetadata.OfType<NotHealthDataAttribute>().Any() && (HttpMethods.IsPost(method) || HttpMethods.IsPut(method))
            && Guid.TryParse(context.RouteData.Values["familyId"]?.ToString(), out var familyId)
            && Guid.TryParse(context.RouteData.Values["childId"]?.ToString(), out var childId))
        {
            var db = context.HttpContext.RequestServices.GetRequiredService<HallyDbContext>();
            await HealthConsentGuard.EnsureAsync(db, familyId, childId, context.HttpContext.RequestAborted);
        }

        await next();
    }
}

/// <summary>Marks a write under a <see cref="HealthWriteAttribute"/> controller that is not health data (emergency contacts).</summary>
[AttributeUsage(AttributeTargets.Method)]
public sealed class NotHealthDataAttribute : Attribute;

/// <summary>The caller must have agreed (on the server) to their content going to the AI service: 403
/// <c>ai.consent_required</c> otherwise, and the app shows the AI consent sheet, saves it and retries.</summary>
[AttributeUsage(AttributeTargets.Method)]
public sealed class RequiresAiConsentAttribute : Attribute, IAsyncActionFilter
{
    public async Task OnActionExecutionAsync(ActionExecutingContext context, ActionExecutionDelegate next)
    {
        var db = context.HttpContext.RequestServices.GetRequiredService<HallyDbContext>();
        var userId = context.HttpContext.User.UserId();
        if (!await db.Users.AnyAsync(u => u.Id == userId && u.AiConsentAt != null, context.HttpContext.RequestAborted))
        {
            throw new ForbiddenException("ai.consent_required", "Agree to the AI service first.");
        }

        await next();
    }
}

public record ConsentDto(string Kind, string Action, Guid? FamilyId, Guid? ChildId, string? ChildName, string? Mode, string TextVersion,
    DateTimeOffset At);

/// <param name="Ai">Current AI consent time (null = not given).</param>
/// <param name="History">The caller's own AI records and the health records of the families they are a parent in, newest first.</param>
public record ConsentsDto(DateTimeOffset? Ai, IReadOnlyList<HealthConsentStateDto> Health, IReadOnlyList<ConsentDto> History);

/// <param name="State">"given", "pending" (the relative has not answered on their phone), "declined" or "none".</param>
/// <param name="DeleteAt">When declined: the day the existing records are deleted unless they agree first.</param>
/// <param name="ByName">The parent who gave it ("Mehmet verdi"); null when the relative answered themselves.</param>
public record HealthConsentStateDto(Guid FamilyId, Guid ChildId, string Name, bool IsElder, string State, string? Mode, DateTimeOffset? At,
    DateTimeOffset? DeleteAt, string? ByName = null, bool ByMe = false);

public record AiConsentRequest(bool Granted, string? Version = null);

/// <param name="Mode">"parent" for a child; for a relative "attested" (the parent got their written or spoken agreement).</param>
public record GiveHealthConsentRequest(string Mode, string? Version = null);

public record ElderConsentRequest(bool Accept, string? Version = null);

public class GiveHealthConsentRequestValidator : AbstractValidator<GiveHealthConsentRequest>
{
    public GiveHealthConsentRequestValidator()
    {
        RuleFor(x => x.Mode).Must(m => m is "parent" or "attested");
        RuleFor(x => x.Version).MaximumLength(20);
    }
}

public class AiConsentRequestValidator : AbstractValidator<AiConsentRequest>
{
    public AiConsentRequestValidator() => RuleFor(x => x.Version).MaximumLength(20);
}

public class ElderConsentRequestValidator : AbstractValidator<ElderConsentRequest>
{
    public ElderConsentRequestValidator() => RuleFor(x => x.Version).MaximumLength(20);
}

/// <summary>Profil → Gizlilik → Onaylarım: the caller's AI consent and the health consents in their families.</summary>
[ApiController]
[Authorize]
[Route("api/v1/me/consents")]
public class MyConsentsController(HallyDbContext db, TimeProvider clock) : ControllerBase
{
    [HttpGet]
    public async Task<ConsentsDto> Get(CancellationToken ct)
    {
        var userId = User.UserId();
        var user = await db.Users.AsNoTracking().FirstAsync(u => u.Id == userId, ct);
        var parentOf = await db.FamilyMembers.AsNoTracking().Where(m => m.UserId == userId && m.Role != FamilyRole.Caregiver)
            .Select(m => m.FamilyId).ToListAsync(ct);
        var people = await db.Children.AsNoTracking().Where(c => parentOf.Contains(c.FamilyId)).OrderBy(c => c.CreatedAt).ToListAsync(ct);
        var byIds = people.Where(c => c.ConsentByUserId != null).Select(c => c.ConsentByUserId!.Value).Distinct().ToList();
        var byNames = await db.Users.AsNoTracking().Where(u => byIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        var health = people.Select(c => HealthConsentController.ToDto(c,
            c.ConsentByUserId is { } by ? byNames.GetValueOrDefault(by) : null, userId)).ToList();

        var names = people.ToDictionary(c => c.Id, c => c.FirstName);
        var history = await db.ConsentRecords.AsNoTracking()
            .Where(r => (r.Kind == ConsentKind.Ai && r.UserId == userId) || (r.Kind == ConsentKind.Health && r.FamilyId != null && parentOf.Contains(r.FamilyId.Value)))
            .OrderByDescending(r => r.CreatedAt).Take(100).ToListAsync(ct);
        return new ConsentsDto(user.AiConsentAt, health, history.Select(r => new ConsentDto(r.Kind.ToString(), r.Action.ToString(), r.FamilyId, r.ChildId,
            r.ChildId is { } id && names.TryGetValue(id, out var n) ? n : null, r.Mode, r.TextVersion, r.CreatedAt)).ToList());
    }

    /// <summary>Saves the AI consent sheet's answer (also sent once by apps that only kept it on the phone).</summary>
    [HttpPut("ai")]
    public async Task<IActionResult> SetAi(AiConsentRequest request, CancellationToken ct)
    {
        var userId = User.UserId();
        var user = await db.Users.FirstAsync(u => u.Id == userId, ct);
        var had = user.AiConsentAt is not null;
        var now = clock.GetUtcNow();
        user.SetAiConsent(request.Granted, now);
        if (had != request.Granted)
        {
            db.ConsentRecords.Add(new ConsentRecord(ConsentKind.Ai, request.Granted ? ConsentAction.Given : ConsentAction.Withdrawn, userId, null, null,
                null, request.Version ?? ConsentTexts.Current, now));
        }

        await db.SaveChangesAsync(ct);
        return NoContent();
    }

    internal static string StateOf(Child c) =>
        c.ConsentAt is not null ? "given" : c.ConsentDeclinedAt is not null ? "declined" : c.IsElder && c.ConsentPending ? "pending" : "none";

    internal static string? ModeOf(HealthConsentMode? mode) => mode switch
    {
        HealthConsentMode.Parent => "parent",
        HealthConsentMode.ElderSelf => "self",
        HealthConsentMode.ElderAttested => "attested",
        _ => null,
    };
}

/// <summary>A parent gives or withdraws the health consent for a child or relative.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/children/{childId:guid}/health-consent")]
public class HealthConsentController(HallyDbContext db, TimeProvider clock) : ControllerBase
{
    /// <summary>"Onaylıyorum" on the health consent sheet. For a relative this is the parent's statement that the
    /// relative agreed in writing or in words; it also lifts a "Hayır" they gave on their phone.</summary>
    [HttpPost]
    public async Task<HealthConsentStateDto> Give(Guid familyId, Guid childId, GiveHealthConsentRequest request, CancellationToken ct)
    {
        var child = await FindAsync(familyId, childId, ct);
        if (child.ConsentDeclinedAt is not null)
        {
            // The relative said "Hayır" themselves: only they can change it, on their phone.
            throw new HealthConsentException("health.consent_declined", child.Id, "This person did not agree; they can change it on their phone.");
        }

        var now = clock.GetUtcNow();
        var mode = child.IsElder ? HealthConsentMode.ElderAttested : HealthConsentMode.Parent;
        child.GiveHealthConsent(mode, User.UserId(), now);
        db.ConsentRecords.Add(new ConsentRecord(ConsentKind.Health, ConsentAction.Given, User.UserId(), familyId, childId,
            MyConsentsController.ModeOf(mode), request.Version ?? ConsentTexts.Current, now));
        await db.SaveChangesAsync(ct);
        return ToDto(child, null, User.UserId());
    }

    /// <summary>"Onayı geri al": the person's health records are deleted now and no new ones can be added.</summary>
    [HttpDelete]
    public async Task<IActionResult> Withdraw(Guid familyId, Guid childId, CancellationToken ct)
    {
        var child = await FindAsync(familyId, childId, ct);
        var now = clock.GetUtcNow();
        child.WithdrawHealthConsent();
        db.ConsentRecords.Add(new ConsentRecord(ConsentKind.Health, ConsentAction.Withdrawn, User.UserId(), familyId, childId, null,
            ConsentTexts.Current, now));
        await db.SaveChangesAsync(ct);
        await HealthConsentGuard.DeleteHealthDataAsync(db, childId, ct);
        return NoContent();
    }

    private async Task<Child> FindAsync(Guid familyId, Guid childId, CancellationToken ct)
    {
        if (!HttpContext.IsParent())
        {
            throw new ForbiddenException("health.consent_parent_only", "Only a parent can change a health consent.");
        }

        return await db.Children.FirstOrDefaultAsync(c => c.Id == childId && c.FamilyId == familyId, ct)
               ?? throw new NotFoundException("child.not_found", "Child not found.");
    }

    internal static HealthConsentStateDto ToDto(Child c, string? byName = null, Guid? me = null) => new(c.FamilyId, c.Id, c.FirstName, c.IsElder,
        MyConsentsController.StateOf(c), MyConsentsController.ModeOf(c.ConsentMode), c.ConsentAt ?? c.ConsentDeclinedAt,
        c.ConsentDeclinedAt?.AddDays(Child.ConsentDeclineGraceDays), byName, me is not null && c.ConsentByUserId == me);
}

/// <summary>Kolay mod: the relative answers the health consent question on their own phone.</summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.Policy)]
[Route("api/v1/elder/consent")]
public class ElderConsentController(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock, ILogger<ElderConsentController> logger)
    : ControllerBase
{
    /// <summary>"Evet" keeps tracking on. "Hayır" stops new medicines and readings, tells the parents, and the existing
    /// records are deleted after 7 days unless the person says "Evet" in the meantime.</summary>
    [HttpPost]
    public async Task<HealthConsentStateDto> Answer(ElderConsentRequest request, CancellationToken ct)
    {
        var person = await db.Children.FirstAsync(c => c.Id == User.ChildId() && c.FamilyId == User.ChildFamilyId(), ct);
        if (!person.IsElder)
        {
            throw new ForbiddenException("elder.only", "Kolay mod is for a relative's phone.");
        }

        var now = clock.GetUtcNow();
        var wasGiven = person.ConsentAt is not null && person.ConsentMode == HealthConsentMode.ElderSelf;
        var wasDeclined = person.ConsentDeclinedAt is not null;
        if (request.Accept)
        {
            person.GiveHealthConsent(HealthConsentMode.ElderSelf, null, now);
        }
        else
        {
            person.DeclineHealthConsent(now);
        }

        if (request.Accept ? !wasGiven : !wasDeclined)
        {
            db.ConsentRecords.Add(new ConsentRecord(ConsentKind.Health, request.Accept ? ConsentAction.Given : ConsentAction.Declined, null,
                person.FamilyId, person.Id, request.Accept ? "self" : null, request.Version ?? ConsentTexts.Current, now));
            await NotifyParentsAsync(person, request.Accept, now, ct);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return HealthConsentController.ToDto(person);
    }

    private async Task NotifyParentsAsync(Child person, bool accepted, DateTimeOffset now, CancellationToken ct)
    {
        try
        {
            var parents = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == person.FamilyId && m.Role != FamilyRole.Caregiver)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct);
            var key = accepted ? "health.consent.given" : "health.consent.declined";
            foreach (var p in parents)
            {
                var lang = Locales.Normalize(p.Locale);
                await publisher.AddAsync(p.Id, person.FamilyId, accepted ? NotificationKind.ConsentGiven : NotificationKind.ConsentDeclined,
                    Texts.Get(lang, key + ".title", ("name", person.FirstName)), Texts.Get(lang, key + ".body", ("name", person.FirstName)),
                    null, person.Id, $"health-consent:{person.Id:N}:{p.Id:N}:{now.ToUnixTimeSeconds()}", ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Health consent notification failed");
        }
    }
}
