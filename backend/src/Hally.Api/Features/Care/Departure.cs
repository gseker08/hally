using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Families;
using Hally.Api.Features.Notifications;
using Hally.Domain.Care;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Domain.Planning;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Care;

/// <summary>Someone a departing caregiver's item can go to: a parent, another caregiver or a relative.</summary>
public record HandoverPersonDto(Guid UserId, string Name, string Role, string? Kinship);

/// <param name="ToUserId">Who takes it over, as already planned (null = nobody yet, or left empty).</param>
public record HandoverTaskDto(Guid Id, string Title, DateTimeOffset? DueAt, Guid? ToUserId);

/// <param name="Weekday">0 Monday … 6 Sunday.</param>
/// <param name="Kind">"DropOff" or "PickUp".</param>
public record HandoverRuleDto(Guid Id, int Weekday, string Kind, TimeOnly? Time, Guid? ToUserId);

public record HandoverOverrideDto(Guid Id, DateOnly Date, string Kind, TimeOnly? Time, Guid? ToUserId);

/// <summary>The handover list for "Ayrılık planla": the caregiver's open tasks and their school runs from today on.</summary>
/// <param name="LastDay">The planned last day (family-local), or null when no departure is planned.</param>
public record HandoverDto(
    DateOnly Today,
    DateOnly? LastDay,
    bool AskHandoff,
    bool AskNote,
    IReadOnlyList<HandoverTaskDto> Tasks,
    IReadOnlyList<HandoverRuleDto> Rules,
    IReadOnlyList<HandoverOverrideDto> Overrides,
    IReadOnlyList<HandoverPersonDto> People);

/// <param name="Kind">"Task", "DutyRule" or "DutyOverride".</param>
/// <param name="ToUserId">Null leaves it unassigned.</param>
public record HandoverItemRequest(string Kind, Guid Id, Guid? ToUserId);

/// <param name="LastDay">Family-local; access ends at the end of this day. Today up to a year ahead.</param>
public record PlanDepartureRequest(DateOnly LastDay, bool AskHandoff = true, bool AskNote = true, IReadOnlyList<HandoverItemRequest>? Items = null);

/// <summary>"Eski bakıcılar".</summary>
public record FormerCaregiverDto(Guid Id, Guid UserId, string DisplayName, DateTimeOffset JoinedAt, DateTimeOffset LeftAt, IReadOnlyList<Guid> ChildIds, bool CanSeeHealth);

public record CaregiverNoteDto(Guid Id, Guid ChildId, Guid? ByUserId, string? ByName, string? Routines, string? Watch, string? Tips, DateTimeOffset UpdatedAt, bool Mine);

public record SaveCaregiverNoteRequest(string? Routines, string? Watch, string? Tips);

/// <summary>
/// A caregiver leaving the family, planned ("Ayrılık planla"): parents pick the last day and who takes over the caregiver's
/// open tasks and school runs; on the last day the caregiver is asked for a final report and a "Bilmeniz gerekenler" note;
/// when access ends the hourly job removes them, the handover is applied and parents get a notification.
/// Former caregivers stay listed so they can be invited back.
/// </summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}")]
public class DepartureController(HallyDbContext db, TimeProvider clock) : ControllerBase
{
    /// <summary>The caregiver's handover list (parents only).</summary>
    [HttpGet("members/{userId:guid}/handover")]
    public async Task<HandoverDto> Handover(Guid familyId, Guid userId, CancellationToken ct)
    {
        var (member, tz) = await Caregiver(familyId, userId, ct);
        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), tz);
        var planned = await db.CaregiverHandovers.AsNoTracking().Where(h => h.FamilyId == familyId && h.CaregiverUserId == userId)
            .ToDictionaryAsync(h => (h.Kind, h.ItemId), h => h.ToUserId, ct);
        Guid? To(HandoverKind kind, Guid id) => planned.GetValueOrDefault((kind, id));

        var tasks = await db.Tasks.AsNoTracking().Where(t => t.FamilyId == familyId && t.AssigneeUserId == userId && t.State == TaskState.Open)
            .OrderBy(t => t.DueAt == null).ThenBy(t => t.DueAt).ToListAsync(ct);
        var rules = await db.DutyRules.AsNoTracking().Where(r => r.FamilyId == familyId && r.AssigneeUserId == userId)
            .OrderBy(r => r.Kind).ThenBy(r => r.Weekday).ToListAsync(ct);
        var overrides = await db.DutyOverrides.AsNoTracking().Where(o => o.FamilyId == familyId && o.AssigneeUserId == userId && o.Date >= today)
            .OrderBy(o => o.Date).ToListAsync(ct);
        var people = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.UserId != userId)
            .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { m.UserId, u.DisplayName, m.Role, m.Kinship, m.CreatedAt })
            .OrderBy(m => m.Role == FamilyRole.Caregiver).ThenBy(m => m.CreatedAt).ToListAsync(ct);

        DateOnly? lastDay = member.Departing && member.AccessUntil is { } until
            ? FamilyTimeZone.LocalDate(until.AddMinutes(-1), tz)
            : null;
        return new HandoverDto(today, lastDay, member.AskHandoff, member.AskNote,
            tasks.Select(t => new HandoverTaskDto(t.Id, t.Title, t.DueAt, To(HandoverKind.Task, t.Id))).ToList(),
            rules.Select(r => new HandoverRuleDto(r.Id, r.Weekday, r.Kind.ToString(), r.Time, To(HandoverKind.DutyRule, r.Id))).ToList(),
            overrides.Select(o => new HandoverOverrideDto(o.Id, o.Date, o.Kind.ToString(), o.Time, To(HandoverKind.DutyOverride, o.Id))).ToList(),
            people.Select(p => new HandoverPersonDto(p.UserId, p.DisplayName, p.Role.ToString(), p.Kinship?.ToString())).ToList());
    }

    /// <summary>Plans (or re-plans) a caregiver's departure: last day, what to ask them, and who takes over what.</summary>
    [HttpPut("members/{userId:guid}/departure")]
    public async Task<HandoverDto> Plan(Guid familyId, Guid userId, PlanDepartureRequest request, CancellationToken ct)
    {
        var (member, tz) = await Caregiver(familyId, userId, ct, track: true);
        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, tz);
        if (request.LastDay < today || request.LastDay > today.AddDays(365))
        {
            throw new DomainException("departure.day_invalid", "The last day is today or up to a year ahead.");
        }

        var people = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.UserId != userId).Select(m => m.UserId).ToListAsync(ct);
        var items = new List<CaregiverHandover>();
        foreach (var item in request.Items ?? [])
        {
            var kind = Enum.TryParse<HandoverKind>(item.Kind, true, out var k) && Enum.IsDefined(k) && !int.TryParse(item.Kind, out _)
                ? k
                : throw new DomainException("departure.kind_invalid", "Kind is Task, DutyRule or DutyOverride.");
            if (item.ToUserId is { } to && !people.Contains(to))
            {
                throw new DomainException("departure.person_invalid", "Hand over to someone in the family.");
            }

            var owned = kind switch
            {
                HandoverKind.Task => await db.Tasks.AnyAsync(t => t.Id == item.Id && t.FamilyId == familyId && t.AssigneeUserId == userId, ct),
                HandoverKind.DutyRule => await db.DutyRules.AnyAsync(r => r.Id == item.Id && r.FamilyId == familyId && r.AssigneeUserId == userId, ct),
                _ => await db.DutyOverrides.AnyAsync(o => o.Id == item.Id && o.FamilyId == familyId && o.AssigneeUserId == userId, ct),
            };
            if (!owned)
            {
                throw new NotFoundException("departure.item_not_found", "That item is not the caregiver's.");
            }

            if (items.All(x => x.Kind != kind || x.ItemId != item.Id))
            {
                items.Add(new CaregiverHandover(familyId, userId, kind, item.Id, item.ToUserId, now));
            }
        }

        member.PlanDeparture(FamilyTimeZone.StartOfDay(request.LastDay.AddDays(1), tz), request.AskHandoff, request.AskNote);
        await db.CaregiverHandovers.Where(h => h.FamilyId == familyId && h.CaregiverUserId == userId).ExecuteDeleteAsync(ct);
        db.CaregiverHandovers.AddRange(items);
        await db.SaveChangesAsync(ct);
        return await Handover(familyId, userId, ct);
    }

    /// <summary>Calls a planned departure off: access no longer ends, the handover plan is dropped.</summary>
    [HttpDelete("members/{userId:guid}/departure")]
    public async Task<IActionResult> Cancel(Guid familyId, Guid userId, CancellationToken ct)
    {
        var (member, _) = await Caregiver(familyId, userId, ct, track: true);
        member.CancelDeparture();
        await db.CaregiverHandovers.Where(h => h.FamilyId == familyId && h.CaregiverUserId == userId).ExecuteDeleteAsync(ct);
        await db.SaveChangesAsync(ct);
        return NoContent();
    }

    /// <summary>"Eski bakıcılar", most recent first (parents only).</summary>
    [HttpGet("former-caregivers")]
    public async Task<List<FormerCaregiverDto>> Former(Guid familyId, CancellationToken ct) =>
        await db.FormerCaregivers.AsNoTracking().Where(f => f.FamilyId == familyId).OrderByDescending(f => f.LeftAt)
            .Select(f => new FormerCaregiverDto(f.Id, f.UserId, f.DisplayName, f.JoinedAt, f.LeftAt, f.ChildIds, f.CanSeeHealth))
            .ToListAsync(ct);

    /// <summary>Removes someone from "Eski bakıcılar" (parents only).</summary>
    [HttpDelete("former-caregivers/{id:guid}")]
    public async Task<IActionResult> ForgetFormer(Guid familyId, Guid id, CancellationToken ct)
    {
        var deleted = await db.FormerCaregivers.Where(f => f.Id == id && f.FamilyId == familyId).ExecuteDeleteAsync(ct);
        return deleted == 0 ? throw new NotFoundException("former.not_found", "Not found.") : NoContent();
    }

    /// <summary>"Bilmeniz gerekenler" notes for a child, newest first. Parents and the child's caregivers see them.</summary>
    [CaregiverAllowed]
    [HttpGet("children/{childId:guid}/caregiver-notes")]
    public async Task<List<CaregiverNoteDto>> Notes(Guid familyId, Guid childId, CancellationToken ct)
    {
        if (!await db.Children.AnyAsync(c => c.Id == childId && c.FamilyId == familyId, ct))
        {
            throw new NotFoundException("child.not_found", "Child not found.");
        }

        var me = User.UserId();
        return await db.CaregiverNotes.AsNoTracking().Where(n => n.FamilyId == familyId && n.ChildId == childId)
            .OrderByDescending(n => n.UpdatedAt)
            .Select(n => new CaregiverNoteDto(n.Id, n.ChildId, n.ByUserId, n.ByName, n.Routines, n.Watch, n.Tips, n.UpdatedAt, n.ByUserId == me))
            .ToListAsync(ct);
    }

    /// <summary>Writes (or rewrites) the signed-in person's note for the child.</summary>
    [CaregiverAllowed]
    [HttpPut("children/{childId:guid}/caregiver-notes/mine")]
    public async Task<CaregiverNoteDto> SaveMine(Guid familyId, Guid childId, SaveCaregiverNoteRequest request, CancellationToken ct)
    {
        if (!await db.Children.AnyAsync(c => c.Id == childId && c.FamilyId == familyId, ct))
        {
            throw new NotFoundException("child.not_found", "Child not found.");
        }

        var me = User.UserId();
        var now = clock.GetUtcNow();
        var name = await db.Users.AsNoTracking().Where(u => u.Id == me).Select(u => u.DisplayName).FirstAsync(ct);
        var note = await db.CaregiverNotes.FirstOrDefaultAsync(n => n.ChildId == childId && n.ByUserId == me, ct);
        if (note is null)
        {
            note = new CaregiverNote(familyId, childId, me, name, now);
            db.CaregiverNotes.Add(note);
        }

        note.Fill(request.Routines, request.Watch, request.Tips, now);
        await db.SaveChangesAsync(ct);
        return new CaregiverNoteDto(note.Id, note.ChildId, note.ByUserId, note.ByName, note.Routines, note.Watch, note.Tips, note.UpdatedAt, true);
    }

    /// <summary>Deletes a note: its author, or a parent.</summary>
    [CaregiverAllowed]
    [HttpDelete("children/{childId:guid}/caregiver-notes/{noteId:guid}")]
    public async Task<IActionResult> DeleteNote(Guid familyId, Guid childId, Guid noteId, CancellationToken ct)
    {
        var me = User.UserId();
        var parent = HttpContext.IsParent();
        var deleted = await db.CaregiverNotes
            .Where(n => n.Id == noteId && n.FamilyId == familyId && n.ChildId == childId && (parent || n.ByUserId == me))
            .ExecuteDeleteAsync(ct);
        return deleted == 0 ? throw new NotFoundException("note.not_found", "Note not found.") : NoContent();
    }

    private async Task<(FamilyMember Member, string Tz)> Caregiver(Guid familyId, Guid userId, CancellationToken ct, bool track = false)
    {
        var q = db.FamilyMembers.Where(m => m.FamilyId == familyId && m.UserId == userId);
        var member = await (track ? q : q.AsNoTracking()).FirstOrDefaultAsync(ct) ?? throw new NotFoundException("member.not_found", "Member not found.");
        if (member.Role != FamilyRole.Caregiver)
        {
            throw new DomainException("member.not_caregiver", "Only a caregiver's departure can be planned.");
        }

        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        return (member, tz);
    }
}

/// <summary>What happens to a member's family items when they leave, and the "left" notification for parents.</summary>
public class CaregiverDepartures(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock, ILogger<CaregiverDepartures> logger)
{
    /// <summary>
    /// Runs inside the leave transaction, before the member is removed. A caregiver's planned handover is applied; school
    /// runs anyone leaving still had are cleared from today on (past ones keep their name as text); a hired caregiver is
    /// remembered in "Eski bakıcılar"; parents other than <paramref name="actorUserId"/> are told.
    /// </summary>
    public async Task OnLeaveAsync(Family family, Guid userId, Guid actorUserId, CancellationToken ct)
    {
        var member = family.MemberOf(userId);
        if (member is null)
        {
            return;
        }

        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, family.TimeZoneId);
        var stays = family.Members.Where(m => m.UserId != userId).Select(m => m.UserId).ToHashSet();
        var name = await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => u.DisplayName).FirstOrDefaultAsync(ct) ?? "";

        var plan = await db.CaregiverHandovers.Where(h => h.FamilyId == family.Id && h.CaregiverUserId == userId).ToListAsync(ct);
        Guid? To(HandoverKind kind, Guid id) => plan.FirstOrDefault(h => h.Kind == kind && h.ItemId == id)?.ToUserId is { } to && stays.Contains(to) ? to : null;

        var moved = 0;
        var unassigned = 0;
        foreach (var task in await db.Tasks.Where(t => t.FamilyId == family.Id && t.AssigneeUserId == userId && t.State == TaskState.Open).ToListAsync(ct))
        {
            var to = To(HandoverKind.Task, task.Id);
            task.Assign(to);
            if (to is null)
            {
                unassigned++;
            }
            else
            {
                moved++;
            }
        }

        var empty = 0;
        foreach (var rule in await db.DutyRules.Where(r => r.FamilyId == family.Id && r.AssigneeUserId == userId).ToListAsync(ct))
        {
            var to = To(HandoverKind.DutyRule, rule.Id);
            rule.Update(to, null, rule.Time);
            if (to is null)
            {
                empty++;
            }
            else
            {
                moved++;
            }
        }

        foreach (var change in await db.DutyOverrides.Where(o => o.FamilyId == family.Id && o.AssigneeUserId == userId).ToListAsync(ct))
        {
            if (change.Date < today)
            {
                change.Update(null, string.IsNullOrWhiteSpace(name) ? null : name[..Math.Min(name.Length, 40)], change.Time);
                continue;
            }

            var to = To(HandoverKind.DutyOverride, change.Id);
            change.Update(to, null, change.Time);
            if (to is null)
            {
                empty++;
            }
            else
            {
                moved++;
            }
        }

        db.CaregiverHandovers.RemoveRange(plan);
        if (member.Role != FamilyRole.Caregiver)
        {
            return;
        }

        if (member.Kinship is null)
        {
            var former = await db.FormerCaregivers.FirstOrDefaultAsync(f => f.FamilyId == family.Id && f.UserId == userId, ct);
            if (former is null)
            {
                db.FormerCaregivers.Add(new FormerCaregiver(family.Id, userId, name, member.CreatedAt, now, member.ChildIds, member.CanSeeHealth));
            }
            else
            {
                former.LeftAgain(name, now, member.ChildIds, member.CanSeeHealth);
            }
        }

        var parents = family.Members.Where(m => m.IsParent && m.UserId != actorUserId && m.UserId != userId).Select(m => m.UserId).ToList();
        if (parents.Count == 0)
        {
            return;
        }

        try
        {
            var first = name.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? name;
            var locales = await db.Users.AsNoTracking().Where(u => parents.Contains(u.Id)).Select(u => new { u.Id, u.Locale }).ToListAsync(ct);
            foreach (var p in locales)
            {
                var (title, body) = DepartureTexts.Left(Locales.Normalize(p.Locale), first, moved, unassigned, empty);
                await publisher.AddAsync(p.Id, family.Id, NotificationKind.CaregiverLeft, title, body, null, null,
                    $"caregiver-left:{userId:N}:{now.ToUnixTimeSeconds()}:{p.Id:N}", ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Caregiver-left notification failed");
        }
    }

    /// <summary>Pushes the notifications added by <see cref="OnLeaveAsync"/>, after the caller committed. Best effort.</summary>
    public async Task FlushAsync(CancellationToken ct)
    {
        try
        {
            await publisher.FlushPushAsync(ct);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Caregiver-left push failed");
        }
    }
}

public static class DepartureTexts
{
    public static (string Title, string Body) Left(string lang, string name, int moved, int unassigned, int empty)
    {
        var parts = new List<string>();
        if (moved > 0)
        {
            parts.Add(Texts.Get(lang, "caregiver.left.moved", ("count", moved)));
        }

        if (unassigned > 0)
        {
            parts.Add(Texts.Get(lang, "caregiver.left.unassigned", ("count", unassigned)));
        }

        if (empty > 0)
        {
            parts.Add(Texts.Get(lang, "caregiver.left.empty", ("count", empty)));
        }

        if (parts.Count == 0)
        {
            parts.Add(Texts.Get(lang, "caregiver.left.none"));
        }

        return (Texts.Get(lang, "caregiver.left.title", ("name", name)), string.Join(" ", parts));
    }
}
