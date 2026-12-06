using FluentAssertions;
using Hally.Api.Features.ChildMode;
using Hally.Domain.Points;

namespace Hally.Api.Tests;

public class ChildBadgesTests
{
    private static readonly DateOnly Day = new(2026, 12, 9);

    private static List<(PointKind Kind, int Points, DateOnly Day)> Many(PointKind kind, int count, int points = 1) =>
        Enumerable.Range(0, count).Select(i => (kind, points, Day.AddDays(-i))).ToList();

    [Fact]
    public void Nothing_earned_means_no_badges()
    {
        ChildBadges.Compute([], new HashSet<DateOnly>()).Should().BeEmpty();
        ChildBadges.Earned([]).Should().Be(0);
    }

    [Fact]
    public void Allowance_and_spending_never_count_as_earned()
    {
        List<(PointKind, int, DateOnly)> entries = [(PointKind.Chore, 5, Day), (PointKind.Allowance, 20, Day), (PointKind.Reward, -4, Day), (PointKind.Allowance, -10, Day)];
        ChildBadges.Earned(entries).Should().Be(5);
        ChildBadges.Compute(entries, new HashSet<DateOnly> { Day }).Should().Equal("first_cherry", "first_reward");
    }

    [Fact]
    public void Counts_unlock_badges_in_catalog_order()
    {
        var entries = Many(PointKind.Chore, 20).Concat(Many(PointKind.Habit, 10)).Concat(Many(PointKind.Mood, 7)).Concat(Many(PointKind.Bedtime, 7, 2))
            .Concat(Many(PointKind.Exam, 5)).Concat(Many(PointKind.Bag, 5)).Concat(Many(PointKind.Activity, 5)).ToList();
        var active = Enumerable.Range(0, 7).Select(i => Day.AddDays(-i)).ToHashSet();
        ChildBadges.Compute(entries, active).Should().Equal(ChildBadges.All.Where(b => b != "first_reward"));
    }

    [Fact]
    public void One_short_of_each_count_unlocks_only_the_first_cherry()
    {
        var entries = Many(PointKind.Chore, 19).Concat(Many(PointKind.Habit, 9)).Concat(Many(PointKind.Mood, 6)).ToList();
        var active = Enumerable.Range(0, 6).Select(i => Day.AddDays(-i)).ToHashSet();
        ChildBadges.Compute(entries, active).Should().Equal("first_cherry");
    }

    [Fact]
    public void Longest_run_finds_the_best_stretch_even_when_broken_since()
    {
        var days = new HashSet<DateOnly> { Day, Day.AddDays(-1), Day.AddDays(-10), Day.AddDays(-11), Day.AddDays(-12), Day.AddDays(-13) };
        ChildBadges.LongestRun(days).Should().Be(4);
        ChildBadges.LongestRun(new HashSet<DateOnly>()).Should().Be(0);
    }
}
