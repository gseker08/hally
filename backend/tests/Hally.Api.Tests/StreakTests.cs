using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Streak;

namespace Hally.Api.Tests;

public class FamilyStreakTests
{
    // Wednesday 9 December 2026.
    private static readonly DateOnly Wed = new(2026, 12, 9);

    private static HashSet<DateOnly> Days(params int[] back) => back.Select(b => Wed.AddDays(-b)).ToHashSet();

    [Fact]
    public void Counts_days_in_a_row_including_today()
    {
        var s = FamilyStreak.Compute(Days(0, 1, 2), Wed);
        s.Days.Should().Be(3);
        s.TodayDone.Should().BeTrue();
        s.RestUsedThisWeek.Should().BeFalse();
        s.Milestone.Should().Be(3);
    }

    [Fact]
    public void Today_not_done_yet_keeps_the_streak_from_yesterday()
    {
        var s = FamilyStreak.Compute(Days(1, 2), Wed);
        s.Days.Should().Be(2);
        s.TodayDone.Should().BeFalse();
    }

    [Fact]
    public void One_missed_day_a_week_is_forgiven_a_second_breaks_it()
    {
        // Done Wed, Mon, Sun, Fri. Tuesday is this week's rest, Saturday last week's; Thursday breaks the chain.
        var s = FamilyStreak.Compute(Days(0, 2, 3, 5), Wed);
        s.Days.Should().Be(6);
        s.RestUsedThisWeek.Should().BeTrue();
        s.Milestone.Should().BeNull();

        // Tuesday and Monday missed in the same week: only one is forgiven, and a rest alone does not count.
        FamilyStreak.Compute(Days(0, 3), Wed).Days.Should().Be(1);
    }

    [Fact]
    public void A_rest_day_never_starts_a_streak()
    {
        FamilyStreak.Compute(Days(0), Wed).Days.Should().Be(1);
        FamilyStreak.Compute(Days(), Wed).Days.Should().Be(0);
    }
}

[Collection(ApiCollection.Name)]
public class StreakApiTests(HallyApiFactory api)
{
    [Fact]
    public async Task Finishing_a_task_today_starts_the_family_streak()
    {
        var client = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        var family = (await (await client.PostIdempotentAsync("/api/v1/families", new { name = "Aile", timeZoneId = "Europe/Istanbul" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";

        (await client.GetFromJsonAsync<StreakDto>($"{f}/streak"))!.Days.Should().Be(0);

        var task = (await (await client.PostIdempotentAsync($"{f}/tasks", new { title = "Ekmek al", allDay = false })).Content.ReadFromJsonAsync<TaskBody>())!;
        (await client.PostIdempotentAsync($"{f}/tasks/{task.Id}/complete", null)).EnsureSuccessStatusCode();

        var s = (await client.GetFromJsonAsync<StreakDto>($"{f}/streak"))!;
        s.Days.Should().Be(1);
        s.TodayDone.Should().BeTrue();
    }
}
