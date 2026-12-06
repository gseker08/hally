using Hally.Api.Common;
using Hally.Api.Auth;
using Hally.Domain.Common;
using Hally.Domain.Planning;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Streak;

/// <param name="Days">Days in a row the family finished at least one task (rest days included).</param>
/// <param name="TodayDone">Whether today already counts; until it does, the streak still stands on yesterday.</param>
/// <param name="RestUsedThisWeek">This week's one rest day has been used to keep the streak.</param>
/// <param name="Milestone">Set when <paramref name="Days"/> is a number worth celebrating (3, 7, 14, 21, 30, then every 50).</param>
public record StreakDto(int Days, bool TodayDone, bool RestUsedThisWeek, int? Milestone);

/// <summary>"Aile serisi": how many days in a row the family got something done together. Computed from finished
/// tasks, nothing is stored. One missed day per week (Monday–Sunday) is forgiven, so a quiet day never breaks it.</summary>
public static class FamilyStreak
{
    private static readonly int[] Milestones = [3, 7, 14, 21, 30];

    public static StreakDto Compute(IReadOnlySet<DateOnly> doneDays, DateOnly today)
    {
        var todayDone = doneDays.Contains(today);
        var kept = new List<(DateOnly Day, bool IsRest)>();
        if (todayDone)
        {
            kept.Add((today, false));
        }

        var rests = new HashSet<DateOnly>();
        var day = today.AddDays(-1);
        for (var i = 0; i < 400; i++, day = day.AddDays(-1))
        {
            if (doneDays.Contains(day))
            {
                kept.Add((day, false));
                continue;
            }

            if (rests.Add(Monday(day)))
            {
                kept.Add((day, true));
                continue;
            }

            break;
        }

        // A rest day only counts when there is a done day before it; trailing rests at the start of the chain go.
        while (kept.Count > 0 && kept[^1].IsRest)
        {
            kept.RemoveAt(kept.Count - 1);
        }

        var days = kept.Count;
        var thisWeek = Monday(today);
        var restUsed = kept.Any(k => k.IsRest && Monday(k.Day) == thisWeek);
        int? milestone = days > 0 && (Milestones.Contains(days) || days % 50 == 0) ? days : null;
        return new StreakDto(days, todayDone, restUsed, milestone);
    }

    private static DateOnly Monday(DateOnly d) => d.AddDays(-(((int)d.DayOfWeek + 6) % 7));
}

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[CaregiverAllowed]
[Route("api/v1/families/{familyId:guid}/streak")]
public class StreakController(HallyDbContext db, TimeProvider clock) : ControllerBase
{
    [HttpGet]
    public async Task<ActionResult<StreakDto>> Get(Guid familyId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var family = await db.Families.AsNoTracking().FirstAsync(f => f.Id == familyId, ct);
        var since = now.AddDays(-400);
        var done = await db.Tasks.AsNoTracking()
            .Where(t => t.FamilyId == familyId && t.State == TaskState.Done && t.CompletedAt >= since)
            .Select(t => new { t.CompletedAt, t.ChildIds, t.AssigneeUserId })
            .ToListAsync(ct);

        // A caregiver's streak counts what they can see: their children's and whole-family tasks.
        var access = HttpContext.Access();
        var me = User.UserId();
        var days = done.Where(t => access.SeesTask(t.ChildIds, t.AssigneeUserId, me))
            .Select(t => DateOnly.FromDateTime(FamilyTimeZone.ToFamilyTime(t.CompletedAt!.Value, family.TimeZoneId).DateTime))
            .ToHashSet();
        var today = DateOnly.FromDateTime(FamilyTimeZone.ToFamilyTime(now, family.TimeZoneId).DateTime);
        return FamilyStreak.Compute(days, today);
    }
}
