using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Messages;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Analytics;
using Hally.Infrastructure.Persistence;
using Hally.Infrastructure.Storage;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Families;

public record CreateFamilyRequest(string Name, string? TimeZoneId);

/// <summary>Fixes the family's name or time zone (the setup wizard's back arrow returns to the name screen).</summary>
public record UpdateFamilyRequest(string Name, string? TimeZoneId);
/// <param name="Color">One of <see cref="ChildColors.All"/>; when omitted a colour no sibling uses is picked.</param>
/// <param name="Kind">"Child" (default) or "Elder" for a "Yakınım" profile.</param>
/// <param name="Relation">Elders: "Mother", "Father", "MaternalGrandmother", "PaternalGrandmother", "Grandfather",
/// "MotherInLaw", "FatherInLaw" or "Other".</param>
/// <param name="Consent">Elders: the relative knows and agreed to their health data being kept (required).</param>
public record AddChildRequest(string FirstName, int? BirthYear, string? Color = null, string? Kind = null, string? Relation = null, bool Consent = false,
    string? ConsentMode = null)
{
    public bool IsElder => string.Equals(Kind, nameof(CareKind.Elder), StringComparison.OrdinalIgnoreCase);
}
/// <param name="Relation">Elders only; null keeps it.</param>
public record UpdateChildRequest(string FirstName, int? BirthYear, string Color, string? Relation = null);
/// <summary>Setup wizard "Hally ile kime bakıyorsun?".</summary>
public record CareForRequest(bool Children, bool Elders);
/// <param name="AccessUntil">Caregivers: when access ends (null = no end).</param>
/// <param name="ChildIds">Caregivers: the children they look after (empty = all). Always empty for parents.</param>
/// <param name="CanSeeHealth">Caregivers: may read the health card. Always true for parents.</param>
/// <param name="PhotoUrl">Relative URL of the member's own photo in this family, or null for none.</param>
/// <param name="Kinship">Caregivers who are relatives: "PaternalGrandmother", "MaternalGrandmother", "Grandfather",
/// "MaternalAunt", "PaternalAunt", "PaternalUncle", "MaternalUncle" or "Other". Null for parents and hired caregivers.</param>
/// <param name="Departing">A parent planned this caregiver's departure; <c>AccessUntil</c> is the end of the last day.</param>
/// <param name="AskHandoff">Departing: the caregiver is asked for a last "Günü bitir" report on the last day.</param>
/// <param name="AskNote">Departing: the caregiver is asked for a "Bilmeniz gerekenler" note on the last day.</param>
/// <param name="CanPropose">Caregivers: may suggest adding or changing timetable, exam, habit, task and chore records (each waits
/// for a parent). Always true for parents, whose changes need no approval.</param>
/// <param name="CanProposeDelete">Caregivers: may also suggest deleting them. Always true for parents.</param>
/// <param name="Look">The drawn avatar from "Profil görünümü" ("drawing:background"), or null for the default drawing.</param>
public record MemberDto(Guid UserId, string DisplayName, string Role, DateTimeOffset? AccessUntil = null, IReadOnlyList<Guid>? ChildIds = null,
    bool CanSeeHealth = true, string? Kinship = null, bool Departing = false, bool AskHandoff = false, bool AskNote = false,
    string? PhotoUrl = null, bool CanPropose = true, bool CanProposeDelete = true, string? Look = null);
/// <summary>"Profil görünümü": a drawn avatar written "drawing:background" (see <see cref="AvatarLook"/>), or null for the default.</summary>
public record LookRequest(string? Look);
/// <summary>What a caregiver can reach. <c>AccessUntil</c> null means until removed; empty <c>ChildIds</c> means every child.</summary>
/// <param name="Kinship">Null keeps the current kinship; "None" turns a relative into a hired caregiver.</param>
/// <param name="CanPropose">"Ekleme ve düzenleme önerebilsin"; null keeps the current value.</param>
/// <param name="CanProposeDelete">"Silme önerebilsin"; null keeps the current value.</param>
public record CaregiverAccessRequest(DateTimeOffset? AccessUntil, IReadOnlyList<Guid>? ChildIds, bool CanSeeHealth, string? Kinship = null,
    bool? CanPropose = null, bool? CanProposeDelete = null);
/// <param name="PhotoUrl">Relative URL of the profile photo (it changes when the photo does), or null for none.</param>
/// <param name="Kind">"Child" or "Elder" ("Yakınım").</param>
/// <param name="Relation">Elders: how they are related, e.g. "Mother". Null for children.</param>
/// <param name="RelationOf">Elders: whose <paramref name="Relation"/> it is (the member who added them). The app shows "Annem"
/// only to them and the first name to everyone else. Null when unknown (added before it was kept).</param>
public record ChildDto(Guid Id, string FirstName, int? BirthYear, string Color, string? PhotoUrl = null, string Kind = "Child", string? Relation = null,
    Guid? RelationOf = null, string HealthConsent = "none", DateTimeOffset? PausedAt = null, string? Look = null, DateOnly? BornOn = null)
{
    public static ChildDto From(Child c) => new(c.Id, c.FirstName, c.BirthYear, c.Color,
        c.PhotoUpdatedAt is { } at ? $"/api/v1/families/{c.FamilyId}/children/{c.Id}/photo?v={at.ToUnixTimeMilliseconds()}" : null,
        c.Kind.ToString(), c.Relation?.ToString(), c.RelationOf, Consents.MyConsentsController.StateOf(c), c.PausedAt, c.Look, c.BornOn);
}
/// <param name="PhotoUrl">Relative URL of the family's profile photo, or null for none.</param>
/// <param name="CaresForChildren">Setup wizard answer: the family looks after children.</param>
/// <param name="CaresForElders">Setup wizard answer: the family looks after an elderly relative ("Yakınım").</param>
public record FamilyDto(Guid Id, string Name, string TimeZoneId, IReadOnlyList<MemberDto> Members, IReadOnlyList<ChildDto> Children,
    string? PhotoUrl = null, bool CaresForChildren = true, bool CaresForElders = false);

public class CreateFamilyRequestValidator : AbstractValidator<CreateFamilyRequest>
{
    public CreateFamilyRequestValidator()
    {
        RuleFor(x => x.Name).NotEmpty().MaximumLength(80);
        RuleFor(x => x.TimeZoneId).Must(tz => tz is null || FamilyTimeZone.IsValid(tz))
            .WithMessage("TimeZoneId must be a valid IANA time zone, e.g. Europe/Istanbul.");
    }
}

public class UpdateFamilyRequestValidator : AbstractValidator<UpdateFamilyRequest>
{
    public UpdateFamilyRequestValidator()
    {
        RuleFor(x => x.Name).NotEmpty().MaximumLength(80);
        RuleFor(x => x.TimeZoneId).Must(tz => tz is null || FamilyTimeZone.IsValid(tz))
            .WithMessage("TimeZoneId must be a valid IANA time zone, e.g. Europe/Istanbul.");
    }
}

public class AddChildRequestValidator : AbstractValidator<AddChildRequest>
{
    public AddChildRequestValidator()
    {
        RuleFor(x => x.FirstName).NotEmpty().MaximumLength(40);
        RuleFor(x => x.BirthYear).InclusiveBetween(DateTime.UtcNow.Year - 25, DateTime.UtcNow.Year).When(x => x.BirthYear.HasValue && !x.IsElder);
        RuleFor(x => x.BirthYear).InclusiveBetween(1900, DateTime.UtcNow.Year).When(x => x.BirthYear.HasValue && x.IsElder);
        RuleFor(x => x.Kind).Must(k => k is null || Enum.TryParse<CareKind>(k, true, out _)).WithMessage("Kind must be Child or Elder.");
        RuleFor(x => x.Relation).Must(r => r is null || Enum.TryParse<ElderRelation>(r, true, out _)).WithMessage("Unknown relation.");
        RuleFor(x => x.Color).Must(ChildColors.IsValid).When(x => x.Color is not null)
            .WithMessage($"Color must be one of: {string.Join(", ", ChildColors.All)}.");
    }
}

public class UpdateChildRequestValidator : AbstractValidator<UpdateChildRequest>
{
    public UpdateChildRequestValidator()
    {
        RuleFor(x => x.FirstName).NotEmpty().MaximumLength(40);
        RuleFor(x => x.BirthYear).InclusiveBetween(1900, DateTime.UtcNow.Year).When(x => x.BirthYear.HasValue);
        RuleFor(x => x.Relation).Must(r => r is null || Enum.TryParse<ElderRelation>(r, true, out _)).WithMessage("Unknown relation.");
        RuleFor(x => x.Color).Must(ChildColors.IsValid).WithMessage($"Color must be one of: {string.Join(", ", ChildColors.All)}.");
    }
}

[ApiController]
[Authorize]
[Route("api/v1/families")]
public class FamiliesController(HallyDbContext db, IAnalytics analytics, IDocumentStore store, TimeProvider clock, ILogger<FamiliesController> logger)
    : ControllerBase
{
    /// <summary>The app sends a small square crop; this leaves room for a full-size photo from older apps.</summary>
    public const long MaxChildPhotoBytes = 5 * 1024 * 1024;

    [HttpPost]
    [Idempotent]
    [ProducesResponseType<FamilyDto>(201)]
    public async Task<IActionResult> Create(CreateFamilyRequest request, CancellationToken ct)
    {
        var userId = User.UserId();
        // One family per person (the owner of one cannot open another); joining other families by invitation stays open.
        if (await db.FamilyMembers.AnyAsync(m => m.UserId == userId && m.Role == FamilyRole.Owner, ct))
        {
            throw new Features.Proposals.ConflictException("family.limit_reached", "You already have a family. Each person can create one family.");
        }

        var family = new Family(request.Name, request.TimeZoneId ?? FamilyTimeZone.Default, userId);
        db.Families.Add(family);
        analytics.Track(AnalyticsEvents.FamilyCreated, userId, family.Id,
            new Dictionary<string, object?> { ["time_zone"] = family.TimeZoneId });
        await db.SaveChangesAsync(ct);

        var dto = await LoadDto(family.Id, ct, scoped: false);
        return CreatedAtAction(nameof(Get), new { familyId = family.Id }, dto);
    }

    [CaregiverAllowed]
    [HttpGet("{familyId:guid}")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<FamilyDto>> Get(Guid familyId, CancellationToken ct) => await LoadDto(familyId, ct);

    /// <summary>Renames the family (and optionally changes its time zone) without creating another one. Parents only.</summary>
    [HttpPut("{familyId:guid}")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<FamilyDto>> Update(Guid familyId, UpdateFamilyRequest request, CancellationToken ct)
    {
        var family = await db.Families.FirstAsync(f => f.Id == familyId, ct);
        family.Rename(request.Name);
        if (request.TimeZoneId is { } tz)
        {
            family.SetTimeZone(tz);
        }

        await db.SaveChangesAsync(ct);
        return await LoadDto(familyId, ct);
    }

    [CaregiverAllowed]
    [HttpGet("{familyId:guid}/members")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<IReadOnlyList<MemberDto>>> Members(Guid familyId, CancellationToken ct) =>
        Ok((await LoadDto(familyId, ct)).Members);

    [HttpPost("{familyId:guid}/children")]
    [Idempotent]
    [Authorize(Policy = Policies.FamilyMember)]
    [ProducesResponseType<ChildDto>(201)]
    public async Task<IActionResult> AddChild(Guid familyId, AddChildRequest request, CancellationToken ct)
    {
        var family = await db.Families.Include(f => f.Children).FirstAsync(f => f.Id == familyId, ct);
        var now = clock.GetUtcNow();
        // A relative's health consent: "self" = they answer on their own Kolay mod phone; otherwise the parent states
        // they got it in writing or in words (Consent = true).
        var selfConsent = request.IsElder && request.ConsentMode == "self";
        var child = request.IsElder
            ? family.AddElder(request.FirstName, request.BirthYear,
                Enum.TryParse<ElderRelation>(request.Relation, true, out var rel) ? rel : ElderRelation.Other,
                request.Consent && !selfConsent ? now : null, request.Color, User.UserId(), selfConsent)
            : family.AddChild(request.FirstName, request.BirthYear, request.Color);
        if (child.IsElder && child.ConsentAt is not null)
        {
            db.ConsentRecords.Add(new Hally.Domain.Privacy.ConsentRecord(Hally.Domain.Privacy.ConsentKind.Health, Hally.Domain.Privacy.ConsentAction.Given,
                User.UserId(), familyId, child.Id, "attested", Consents.ConsentTexts.Current, now));
        }

        analytics.Track(AnalyticsEvents.ChildAdded, User.UserId(), familyId,
            new Dictionary<string, object?> { ["kind"] = child.Kind.ToString() });
        await db.SaveChangesAsync(ct);
        return StatusCode(201, ChildDto.From(child));
    }

    [HttpPut("{familyId:guid}/children/{childId:guid}")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<ChildDto>> UpdateChild(Guid familyId, Guid childId, UpdateChildRequest request, CancellationToken ct)
    {
        var child = await db.Children.FirstOrDefaultAsync(c => c.FamilyId == familyId && c.Id == childId, ct)
                    ?? throw new NotFoundException("child.not_found", "Child not found.");
        child.Update(request.FirstName, request.BirthYear, request.Color);
        if (child.IsElder && Enum.TryParse<ElderRelation>(request.Relation, true, out var rel))
        {
            child.SetRelation(rel, User.UserId());
        }

        await db.SaveChangesAsync(ct);
        return ChildDto.From(child);
    }

    /// <summary>Setup wizard "Hally ile kime bakıyorsun?": children, a relative ("Yakınım") or both. Parents only.</summary>
    [HttpPut("{familyId:guid}/care-for")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<FamilyDto>> SetCareFor(Guid familyId, CareForRequest request, CancellationToken ct)
    {
        var family = await db.Families.FirstAsync(f => f.Id == familyId, ct);
        family.SetCareFor(request.Children, request.Elders);
        await db.SaveChangesAsync(ct);
        return await LoadDto(familyId, ct);
    }

    /// <summary>"Ara ver": keeps everything but stops reminders, the daily check-in, care visits and the relative's phone
    /// ("Hally şu an kapalı"). Parents only. The other adults get a short note.</summary>
    [HttpPost("{familyId:guid}/children/{childId:guid}/pause")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<ChildDto>> PauseChild(Guid familyId, Guid childId, [FromServices] Notifications.NotificationPublisher publisher,
        CancellationToken ct)
    {
        var child = await db.Children.FirstOrDefaultAsync(c => c.FamilyId == familyId && c.Id == childId, ct)
                    ?? throw new NotFoundException("child.not_found", "Child not found.");
        if (!child.Paused)
        {
            child.Pause(clock.GetUtcNow());
            await db.SaveChangesAsync(ct);
            await NotifyPauseAsync(publisher, child, paused: true, ct);
        }

        return ChildDto.From(child);
    }

    /// <summary>"Geri aç": everything continues where it stopped.</summary>
    [HttpPost("{familyId:guid}/children/{childId:guid}/resume")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<ChildDto>> ResumeChild(Guid familyId, Guid childId, [FromServices] Notifications.NotificationPublisher publisher,
        CancellationToken ct)
    {
        var child = await db.Children.FirstOrDefaultAsync(c => c.FamilyId == familyId && c.Id == childId, ct)
                    ?? throw new NotFoundException("child.not_found", "Child not found.");
        if (child.Paused)
        {
            child.Resume();
            await db.SaveChangesAsync(ct);
            await NotifyPauseAsync(publisher, child, paused: false, ct);
        }

        return ChildDto.From(child);
    }

    private async Task NotifyPauseAsync(Notifications.NotificationPublisher publisher, Child child, bool paused, CancellationToken ct)
    {
        var me = User.UserId();
        var others = await db.FamilyMembers.AsNoTracking()
            .Where(m => m.FamilyId == child.FamilyId && m.UserId != me && m.Role != FamilyRole.Caregiver).Select(m => m.UserId).ToListAsync(ct);
        if (others.Count == 0)
        {
            return;
        }

        var by = await db.Users.AsNoTracking().Where(u => u.Id == me).Select(u => u.DisplayName).FirstAsync(ct);
        var locales = await db.Users.AsNoTracking().Where(u => others.Contains(u.Id)).Select(u => new { u.Id, u.Locale }).ToListAsync(ct);
        var key = paused ? "profile.paused" : "profile.resumed";
        var stamp = clock.GetUtcNow().ToUnixTimeSeconds();
        foreach (var u in locales)
        {
            await publisher.AddAsync(u.Id, child.FamilyId, NotificationKind.ProfilePaused, Texts.Get(u.Locale, $"{key}.title", ("person", child.FirstName)),
                Texts.Get(u.Locale, $"{key}.body", ("by", by)), null, child.Id, $"{key}:{child.Id:N}:{u.Id:N}:{stamp}", ct);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
    }

    /// <summary>Removes a child profile and untags it from every task and event (the items themselves stay).</summary>
    [HttpDelete("{familyId:guid}/children/{childId:guid}")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<IActionResult> DeleteChild(Guid familyId, Guid childId, CancellationToken ct)
    {
        var child = await db.Children.FirstOrDefaultAsync(c => c.FamilyId == familyId && c.Id == childId, ct)
                    ?? throw new NotFoundException("child.not_found", "Child not found.");
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"UPDATE tasks SET child_ids = array_remove(child_ids, {childId}) WHERE family_id = {familyId} AND {childId} = ANY(child_ids)", ct);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"UPDATE events SET child_ids = array_remove(child_ids, {childId}) WHERE family_id = {familyId} AND {childId} = ANY(child_ids)", ct);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"UPDATE places SET watch_ids = array_remove(watch_ids, {childId}) WHERE family_id = {familyId} AND {childId} = ANY(watch_ids)", ct);
        await db.LocationShares.Where(s => s.FamilyId == familyId && s.Kind == Hally.Domain.Location.LocationSubject.Child && s.SubjectId == childId).ExecuteDeleteAsync(ct);
        await db.PlaceVisits.Where(v => v.FamilyId == familyId && v.Kind == Hally.Domain.Location.LocationSubject.Child && v.SubjectId == childId).ExecuteDeleteAsync(ct);
        if (child.IsElder)
        {
            // A relative's care costs are about them and only for the siblings sharing them: they go with the profile
            // (a child's costs stay as household costs).
            await db.Expenses.Where(e => e.FamilyId == familyId && e.ChildId == childId).ExecuteDeleteAsync(ct);
        }

        var photoKey = child.PhotoKey;
        // Chats with the child's phone go with the child (cascade): their photos and recordings are removed from storage too.
        // So do the child's sibling chats and what the child wrote in the "Kardeşler" group.
        var chatFiles = await db.FamilyMessages
            .Where(m => (m.PhotoKey != null || m.VoiceKey != null) &&
                        (m.SenderChildId == childId || db.MessageThreads.Any(t => t.Id == m.ThreadId && (t.ChildId == childId || t.ChildBId == childId))))
            .Select(m => new { m.PhotoKey, m.VoiceKey }).ToListAsync(ct);
        db.Children.Remove(child);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        await DeleteFileAsync(photoKey);
        foreach (var f in chatFiles)
        {
            await DeleteFileAsync(f.PhotoKey);
            await DeleteFileAsync(f.VoiceKey);
        }
        return NoContent();
    }

    /// <summary>Sets or replaces the child's profile photo (JPEG, PNG, WebP or HEIC, up to 5 MB). Stored encrypted like chat photos.</summary>
    [HttpPut("{familyId:guid}/children/{childId:guid}/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    [RequestSizeLimit(MaxChildPhotoBytes + 64 * 1024)]
    public async Task<ActionResult<ChildDto>> SetChildPhoto(Guid familyId, Guid childId, IFormFile? file, CancellationToken ct)
    {
        var child = await db.Children.FirstOrDefaultAsync(c => c.FamilyId == familyId && c.Id == childId, ct)
                    ?? throw new NotFoundException("child.not_found", "Child not found.");
        if (file is null || file.Length == 0 || file.Length > MaxChildPhotoBytes)
        {
            throw new DomainException("child.photo_invalid", "Send a JPEG, PNG, WebP or HEIC photo up to 5 MB.");
        }

        using var ms = new MemoryStream();
        await file.CopyToAsync(ms, ct);
        var bytes = ms.ToArray();
        // Trust the bytes, not the declared type: the photo is served back with this content type.
        var contentType = PhotoFormat.Detect(bytes)
                          ?? throw new DomainException("child.photo_invalid", "Send a JPEG, PNG, WebP or HEIC photo up to 5 MB.");

        var key = await store.SaveAsync(familyId, bytes, ct);
        string? old;
        try
        {
            old = child.SetPhoto(key, contentType, clock.GetUtcNow());
            await db.SaveChangesAsync(ct);
        }
        catch
        {
            await store.DeleteAsync(key, CancellationToken.None);
            throw;
        }

        await DeleteFileAsync(old);
        return ChildDto.From(child);
    }

    /// <summary>"Profil görünümü" for a child or a relative ("Yakınım"): a drawn avatar, or null for the default drawing. Parents only.</summary>
    [HttpPut("{familyId:guid}/children/{childId:guid}/look")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<ChildDto>> SetChildLook(Guid familyId, Guid childId, LookRequest body, CancellationToken ct)
    {
        var child = await db.Children.FirstOrDefaultAsync(c => c.FamilyId == familyId && c.Id == childId, ct)
                    ?? throw new NotFoundException("child.not_found", "Child not found.");
        child.SetLook(body.Look);
        await db.SaveChangesAsync(ct);
        return ChildDto.From(child);
    }

    /// <summary>"Profil görünümü" for the signed-in member: a drawn avatar, or null for the default. Every adult can, caregivers too.</summary>
    [CaregiverAllowed]
    [HttpPut("{familyId:guid}/members/me/look")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<LookRequest>> SetMyLook(Guid familyId, LookRequest body, CancellationToken ct)
    {
        var me = User.UserId();
        var member = await db.FamilyMembers.FirstOrDefaultAsync(m => m.FamilyId == familyId && m.UserId == me, ct)
                     ?? throw new NotFoundException("member.not_found", "Member not found.");
        member.SetLook(body.Look);
        await db.SaveChangesAsync(ct);
        return new LookRequest(member.Look);
    }

    /// <summary>The child's profile photo, decrypted. Only members of the family can read it.</summary>
    [CaregiverAllowed]
    [HttpGet("{familyId:guid}/children/{childId:guid}/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<IActionResult> ChildPhoto(Guid familyId, Guid childId, CancellationToken ct)
    {
        var child = await db.Children.AsNoTracking().FirstOrDefaultAsync(c => c.FamilyId == familyId && c.Id == childId, ct);
        if (child?.PhotoKey is null || await store.ReadAsync(child.PhotoKey, ct) is not { } bytes)
        {
            throw new NotFoundException("child.photo_not_found", "Photo not found.");
        }

        // The URL carries the photo's version, so a cached copy never goes stale.
        Response.Headers.CacheControl = "private, max-age=31536000, immutable";
        Response.Headers.XContentTypeOptions = "nosniff";
        return File(bytes, child.PhotoContentType ?? "image/jpeg");
    }

    /// <summary>Removes the child's profile photo; the app shows the initial again.</summary>
    [HttpDelete("{familyId:guid}/children/{childId:guid}/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<ChildDto>> DeleteChildPhoto(Guid familyId, Guid childId, CancellationToken ct)
    {
        var child = await db.Children.FirstOrDefaultAsync(c => c.FamilyId == familyId && c.Id == childId, ct)
                    ?? throw new NotFoundException("child.not_found", "Child not found.");
        var old = child.RemovePhoto();
        await db.SaveChangesAsync(ct);
        await DeleteFileAsync(old);
        return ChildDto.From(child);
    }

    private async Task DeleteFileAsync(string? key)
    {
        if (key is null)
        {
            return;
        }

        try
        {
            await store.DeleteAsync(key, CancellationToken.None);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // The row no longer points at it. Log it so an operator can remove the leftover encrypted file.
            logger.LogWarning(ex, "Could not delete a replaced child photo");
        }
    }

    /// <summary>Changes what a caregiver can reach: end date, children and health card. Parents only.</summary>
    [HttpPut("{familyId:guid}/members/{userId:guid}/access")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<MemberDto>> SetCaregiverAccess(Guid familyId, Guid userId, CaregiverAccessRequest request, CancellationToken ct)
    {
        var family = await db.Families.Include(f => f.Members).Include(f => f.Children).FirstAsync(f => f.Id == familyId, ct);
        var member = family.MemberOf(userId) ?? throw new NotFoundException("member.not_found", "Member not found.");
        var kinship = request.Kinship is null ? member.Kinship : KinshipNames.Parse(request.Kinship);
        var access = new CaregiverAccess(request.AccessUntil, request.ChildIds ?? [], request.CanSeeHealth, kinship,
            request.CanPropose ?? member.CanPropose, request.CanProposeDelete ?? member.CanProposeDelete);
        access.Validate(family, clock.GetUtcNow());
        member.SetCaregiverAccess(access);
        await db.SaveChangesAsync(ct);
        return (await LoadDto(familyId, ct)).Members.First(m => m.UserId == userId);
    }

    /// <summary>Removes a caregiver from the family right away. Parents leave themselves; one parent cannot remove another.</summary>
    [HttpDelete("{familyId:guid}/members/{userId:guid}")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<IActionResult> RemoveCaregiver(Guid familyId, Guid userId, [FromServices] Privacy.AccountService accounts, CancellationToken ct)
    {
        var member = await db.FamilyMembers.AsNoTracking().FirstOrDefaultAsync(m => m.FamilyId == familyId && m.UserId == userId, ct)
                     ?? throw new NotFoundException("member.not_found", "Member not found.");
        if (member.Role != FamilyRole.Caregiver)
        {
            throw new DomainException("member.not_caregiver", "Only caregivers can be removed by a parent.");
        }

        await accounts.LeaveFamilyAsync(userId, familyId, ct, User.UserId());
        return NoContent();
    }

    private async Task<FamilyDto> LoadDto(Guid familyId, CancellationToken ct, bool scoped = true)
    {
        var family = await db.Families.AsNoTracking().Include(f => f.Children)
                         .FirstOrDefaultAsync(f => f.Id == familyId, ct)
                     ?? throw new NotFoundException("family.not_found", "Family not found.");
        var members = await db.FamilyMembers.AsNoTracking()
            .Where(m => m.FamilyId == familyId)
            .Join(db.Users, m => m.UserId, u => u.Id, (m, u) => new { m.UserId, u.DisplayName, m.Role, m.CreatedAt, m.AccessUntil, m.ChildIds, m.CanSeeHealth, m.Kinship, m.Departing, m.AskHandoff, m.AskNote, m.PhotoUpdatedAt, m.CanPropose, m.CanProposeDelete, m.Look })
            .OrderBy(m => m.CreatedAt)
            .ToListAsync(ct);

        // A caregiver sees only the children they look after. A family being created has only its parent.
        var access = scoped ? HttpContext.Access() : null;
        return new FamilyDto(family.Id, family.Name, family.TimeZoneId,
            members.Select(m => m.Role == FamilyRole.Caregiver
                ? new MemberDto(m.UserId, m.DisplayName, m.Role.ToString(), m.AccessUntil, m.ChildIds, m.CanSeeHealth, m.Kinship?.ToString(),
                    m.Departing, m.AskHandoff, m.AskNote, PhotoUrls.Member(familyId, m.UserId, m.PhotoUpdatedAt), m.CanPropose, m.CanProposeDelete, m.Look)
                : new MemberDto(m.UserId, m.DisplayName, m.Role.ToString(), null, [], true,
                    PhotoUrl: PhotoUrls.Member(familyId, m.UserId, m.PhotoUpdatedAt), Look: m.Look)).ToList(),
            family.Children.Where(c => access?.SeesChild(c.Id) ?? true).OrderBy(c => c.CreatedAt).Select(ChildDto.From).ToList(),
            PhotoUrls.Family(family), family.CaresForChildren, family.CaresForElders);
    }
}
