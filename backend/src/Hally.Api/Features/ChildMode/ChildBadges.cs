using Hally.Domain.Points;

namespace Hally.Api.Features.ChildMode;

/// <summary>
/// The child's tree: lifetime cherries earned (the level comes from it on the phone) and the badges, all read from the
/// cherry ledger so nothing new is stored. Allowance lines never count, and spending cherries never lowers a level.
/// </summary>
public static class ChildBadges
{
    /// <summary>Every badge in the order the phone shows them.</summary>
    public static readonly IReadOnlyList<string> All =
        ["first_cherry", "helper", "habit_hero", "feelings", "sleep_hero", "busy_bee", "bag_ready", "streak_7", "screen_free", "first_reward"];

    public static int Earned(IEnumerable<(PointKind Kind, int Points, DateOnly Day)> entries) =>
        entries.Where(e => e.Points > 0 && e.Kind != PointKind.Allowance).Sum(e => e.Points);

    /// <summary>The badges earned so far, in <see cref="All"/> order.</summary>
    public static IReadOnlyList<string> Compute(IReadOnlyCollection<(PointKind Kind, int Points, DateOnly Day)> entries, IReadOnlySet<DateOnly> activeDays)
    {
        int Count(PointKind kind) => entries.Count(e => e.Kind == kind && e.Points > 0);
        var earned = new HashSet<string>();
        if (Earned(entries) > 0)
        {
            earned.Add("first_cherry");
        }

        if (Count(PointKind.Chore) >= 20)
        {
            earned.Add("helper");
        }

        if (Count(PointKind.Habit) >= 10)
        {
            earned.Add("habit_hero");
        }

        if (Count(PointKind.Mood) >= 7)
        {
            earned.Add("feelings");
        }

        if (Count(PointKind.Bedtime) >= 7)
        {
            earned.Add("sleep_hero");
        }

        if (Count(PointKind.Exam) >= 5)
        {
            earned.Add("busy_bee");
        }

        if (Count(PointKind.Bag) >= 5)
        {
            earned.Add("bag_ready");
        }

        if (LongestRun(activeDays) >= 7)
        {
            earned.Add("streak_7");
        }

        if (Count(PointKind.Activity) >= 5)
        {
            earned.Add("screen_free");
        }

        if (entries.Any(e => e.Kind == PointKind.Reward && e.Points < 0))
        {
            earned.Add("first_reward");
        }

        return All.Where(earned.Contains).ToList();
    }

    /// <summary>The most days in a row in the set.</summary>
    public static int LongestRun(IReadOnlySet<DateOnly> days)
    {
        var best = 0;
        foreach (var d in days)
        {
            if (days.Contains(d.AddDays(-1)))
            {
                continue;
            }

            var n = 1;
            while (days.Contains(d.AddDays(n)))
            {
                n++;
            }

            best = Math.Max(best, n);
        }

        return best;
    }
}
