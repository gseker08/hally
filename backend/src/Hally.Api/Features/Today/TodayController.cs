using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Events;
using Hally.Api.Features.Proposals;
using Hally.Api.Features.Tasks;
using Hally.Domain.Capture;
using Hally.Domain.Common;
using Hally.Domain.Planning;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Today;

public record TodayDto(string Date, string TimeZoneId, IReadOnlyList<TaskDto> Overdue, IReadOnlyList<TaskDto> DueToday,
    IReadOnlyList<EventDto> Events, IReadOnlyList<ProposalDto> WaitingForYou, IReadOnlyList<TaskDto> DoneToday);

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[CaregiverAllowed]
[Route("api/v1/families/{familyId:guid}/today")]
public class TodayController(HallyDbContext db, TimeProvider clock) : ControllerBase
{
    /// <summary>The family's day in its own time zone: overdue and due tasks, events and pending proposals.</summary>
    [HttpGet]
    public async Task<ActionResult<TodayDto>> Get(Guid familyId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var family = await db.Families.AsNoTracking().FirstAsync(f => f.Id == familyId, ct);
        var zone = TimeZoneInfo.FindSystemTimeZoneById(family.TimeZoneId);
        var localToday = DateOnly.FromDateTime(FamilyTimeZone.ToFamilyTime(now, family.TimeZoneId).DateTime);
        var dayStart = ProposalEngine.ToUtc(localToday.ToString("yyyy-MM-dd"), null, zone)!.Value;
        var dayEnd = ProposalEngine.ToUtc(localToday.AddDays(1).ToString("yyyy-MM-dd"), null, zone)!.Value;

        var open = await db.Tasks.AsNoTracking()
            .Where(t => t.FamilyId == familyId && t.State == TaskState.Open && t.DueAt != null && t.DueAt < dayEnd)
            .OrderBy(t => t.DueAt).ToListAsync(ct);
        // Finished today, whatever their due date: fills each person's ring on Today ("8 of 11 done").
        var done = await db.Tasks.AsNoTracking()
            .Where(t => t.FamilyId == familyId && t.State == TaskState.Done && t.CompletedAt >= dayStart && t.CompletedAt < dayEnd)
            .OrderBy(t => t.CompletedAt).Take(200).ToListAsync(ct);
        var events = await db.EventsInRangeAsync(familyId, dayStart, dayEnd, family.TimeZoneId, ct);
        var pending = await db.Proposals.AsNoTracking()
            .Where(p => p.FamilyId == familyId && p.Status == ProposalStatus.Pending && p.ExpiresAt > now)
            .OrderBy(p => p.CreatedAt).Take(50).ToListAsync(ct);

        // Caregivers see their children's (and whole-family) items, and no AI proposals: approving them is for parents.
        var access = HttpContext.Access();
        var me = User.UserId();
        open = open.Where(t => access.SeesTask(t.ChildIds, t.AssigneeUserId, me, t.CreatedByUserId)).ToList();
        done = done.Where(t => access.SeesTask(t.ChildIds, t.AssigneeUserId, me, t.CreatedByUserId)).ToList();
        events = events.Where(e => access.SeesTagged(e.ChildIds)).ToList();
        if (!access.IsParent)
        {
            pending.Clear();
        }

        var sources = await ProposalsController.SourcesAsync(db, pending, ct);
        return new TodayDto(
            localToday.ToString("yyyy-MM-dd"),
            family.TimeZoneId,
            open.Where(t => t.DueAt < dayStart).Select(t => TasksController.ToDto(t, now)).ToList(),
            open.Where(t => t.DueAt >= dayStart).Select(t => TasksController.ToDto(t, now)).ToList(),
            events.Select(EventsController.ToDto).ToList(),
            pending.Select(p => ProposalsController.ToDto(p, now, sources)).ToList(),
            done.Select(t => TasksController.ToDto(t, now)).ToList());
    }
}
