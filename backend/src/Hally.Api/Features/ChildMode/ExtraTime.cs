using Hally.Api.Features.ScreenTime;
using Hally.Domain.ChildMode;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.ChildMode;

/// <summary>
/// Adds extra screen minutes for today so the child gets all of them from now on. When the child is already past
/// today's limit (the phone counted a little after the lock, the parents' timer ran on, or a lock came late), "+15 dk"
/// must not open the phone for only the few minutes above what was used: the part already over the limit is covered by
/// a <see cref="BonusSource.CatchUp"/> grant, which counts toward the limit but is not shown as extra time given.
/// Caller saves.
/// </summary>
public class ExtraTime(HallyDbContext db, ScreenTimeService screenTime)
{
    public async Task AddAsync(Guid familyId, Guid childId, DateOnly today, int minutes, BonusSource source, Guid? byUserId,
        DateTimeOffset now, CancellationToken ct, int? phoneSeconds = null)
    {
        var over = await OverMinutesAsync(familyId, childId, today, ct, phoneSeconds);
        if (over > 0)
        {
            db.ScreenBonuses.Add(new ScreenBonus(familyId, childId, today, Math.Min(over, ScreenBonus.MaxMinutes), BonusSource.CatchUp, byUserId, now));
        }

        db.ScreenBonuses.Add(new ScreenBonus(familyId, childId, today, minutes, source, byUserId, now));
    }

    /// <param name="phoneSeconds">What the device had counted when the time was given (a code used offline is reported
    /// later); null = its last report.</param>
    /// <summary>Whole minutes used today beyond goal + extra time so far; 0 without a goal or when time is left.</summary>
    public async Task<int> OverMinutesAsync(Guid familyId, Guid childId, DateOnly today, CancellationToken ct, int? phoneSeconds = null)
    {
        var goal = await db.Children.AsNoTracking().Where(c => c.Id == childId && c.FamilyId == familyId).Select(c => c.DailyScreenMinutes).FirstOrDefaultAsync(ct);
        if (goal is not { } g)
        {
            return 0;
        }

        var bonus = await db.ScreenBonuses.AsNoTracking().Where(b => b.ChildId == childId && b.Day == today).SumAsync(b => b.Minutes, ct);
        var phone = phoneSeconds ?? await db.ScreenUsages.AsNoTracking().Where(u => u.ChildId == childId && u.Day == today).Select(u => (int?)u.Seconds).FirstOrDefaultAsync(ct) ?? 0;
        var timer = (await screenTime.StatusAsync(familyId, childId, ct)).TodaySeconds;
        var used = Math.Max(phone, timer);
        var overSeconds = used - (g + bonus) * 60;
        return overSeconds <= 0 ? 0 : (overSeconds + 59) / 60;
    }
}
