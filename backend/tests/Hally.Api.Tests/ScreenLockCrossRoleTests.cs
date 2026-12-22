using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Xunit;

namespace Hally.Api.Tests;

/// <summary>Who can loosen or tighten a child's screen lock ("Süren doldu", bedtime, blocked apps, site filter), across
/// parents, caregivers, relatives, an expired caregiver, the child's own phone, another family, and the day changing.</summary>
[Collection(ApiCollection.Name)]
public class ScreenLockCrossRoleTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private sealed record Setup(HttpClient Parent, HttpClient Partner, string F, Guid Ela, Guid Deniz, HttpClient Kid);

    private async Task<Setup> FamilyAsync()
    {
        var parent = await api.SignInAsync(Email(), "Ayşe");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = TestZones.Daytime(api.Clock) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var ela = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var deniz = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Deniz" })).Content.ReadFromJsonAsync<ChildBody>())!;

        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var partner = await api.SignInAsync(Email(), "Mehmet");
        (await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);

        var code = (await (await parent.PostAsync($"{f}/children/{ela.Id}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code, deviceName = "Ela tablet" }))
            .Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        return new Setup(parent, partner, f, ela.Id, deniz.Id, kid);
    }

    private async Task<HttpClient> JoinAsync(Setup s, object invitation)
    {
        var invite = (await (await s.Parent.PostIdempotentAsync($"{s.F}/invitations", invitation)).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var client = await api.SignInAsync(Email(), "Zeynep");
        (await client.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        return client;
    }

    private Task<ChildScreenStatusBody> Report(HttpClient kid, int seconds) =>
        kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = seconds }).ContinueWith(t => t.Result.Content.ReadFromJsonAsync<ChildScreenStatusBody>()).Unwrap()!;

    /// <summary>Everything that would loosen a lock is for parents only.</summary>
    private async Task CannotLoosen(HttpClient who, Setup s, Guid childId, string because)
    {
        var c = $"{s.F}/children/{childId}";
        (await who.PutAsJsonAsync($"{c}/screen-time/goal", new { dailyMinutes = 300 })).StatusCode.Should().Be(HttpStatusCode.Forbidden, because);
        (await who.PutAsJsonAsync($"{c}/screen-time/goal", new { dailyMinutes = (int?)null })).StatusCode.Should().Be(HttpStatusCode.Forbidden, because);
        (await who.PostAsJsonAsync($"{c}/screen-bonus", new { minutes = 60 })).StatusCode.Should().Be(HttpStatusCode.Forbidden, because);
        (await who.GetAsync($"{s.F}/asks")).StatusCode.Should().Be(HttpStatusCode.Forbidden, because);
        (await who.PostAsJsonAsync($"{s.F}/asks/{Guid.NewGuid()}/answer", new { yes = true })).StatusCode.Should().Be(HttpStatusCode.Forbidden, because);
        (await who.PutAsJsonAsync($"{c}/bedtime", new { time = "21:00", steps = new[] { new { title = "Uyu", emoji = "🛏️" } }, enabled = false, lockUntilMorning = false, cherries = 0 }))
            .StatusCode.Should().Be(HttpStatusCode.Forbidden, because);
        (await who.PutAsJsonAsync($"{c}/apps/com.roblox.client", new { rule = "Allowed" })).StatusCode.Should().Be(HttpStatusCode.Forbidden, because);
        (await who.PutAsJsonAsync($"{c}/web", new { safe = false, allowListOnly = false })).StatusCode.Should().Be(HttpStatusCode.Forbidden, because);
        (await who.PostAsync($"{c}/pairing-code", null)).StatusCode.Should().Be(HttpStatusCode.Forbidden, because);
    }

    [Fact]
    public async Task Caregivers_and_relatives_cannot_loosen_a_lock_and_time_only_goes_up()
    {
        var s = await FamilyAsync();
        await s.Parent.PutAsJsonAsync($"{s.F}/children/{s.Ela}/screen-time/goal", new { dailyMinutes = 30 });
        (await Report(s.Kid, 31 * 60)).Locked.Should().BeTrue();

        var caregiver = await JoinAsync(s, new { role = "caregiver", childIds = new[] { s.Ela } });
        var relative = await JoinAsync(s, new { role = "relative", kinship = "PaternalGrandmother" });
        await CannotLoosen(caregiver, s, s.Ela, "a caregiver cannot loosen the lock of their own child");
        await CannotLoosen(relative, s, s.Ela, "a relative cannot loosen the lock");

        // The caregiver can run the timer for the child they look after; it only ever adds time.
        (await caregiver.PostIdempotentAsync($"{s.F}/children/{s.Ela}/screen-time/start", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        (await caregiver.PostIdempotentAsync($"{s.F}/children/{s.Ela}/screen-time/stop", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        (await caregiver.PostAsJsonAsync($"{s.F}/children/{s.Ela}/screen-time/entries", new { minutes = 10 })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await caregiver.PostAsJsonAsync($"{s.F}/children/{s.Ela}/screen-time/entries", new { minutes = -60 })).StatusCode.Should().Be(HttpStatusCode.BadRequest);
        (await caregiver.GetAsync($"{s.F}/children/{s.Ela}/device-screen")).StatusCode.Should().Be(HttpStatusCode.OK);
        (await s.Parent.GetFromJsonAsync<ChildScreenStatusBody>($"{s.F}/children/{s.Ela}/device-screen"))!.Locked.Should().BeTrue("nothing they did lowered the time");

        // ...but not for a child outside their list.
        foreach (var path in new[] { "screen-time/start", "screen-time/stop" })
        {
            (await caregiver.PostIdempotentAsync($"{s.F}/children/{s.Deniz}/{path}", null)).StatusCode.Should().Be(HttpStatusCode.Forbidden, path);
        }

        (await caregiver.PostAsJsonAsync($"{s.F}/children/{s.Deniz}/screen-time/entries", new { minutes = 10 })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await caregiver.GetAsync($"{s.F}/children/{s.Deniz}/device-screen")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task A_caregiver_whose_access_ended_cannot_touch_the_timer()
    {
        var s = await FamilyAsync();
        var caregiver = await JoinAsync(s, new { role = "caregiver", childIds = new[] { s.Ela }, accessUntil = api.Clock.GetUtcNow().AddHours(1) });
        (await caregiver.PostIdempotentAsync($"{s.F}/children/{s.Ela}/screen-time/start", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        api.Clock.Advance(TimeSpan.FromHours(2));
        try
        {
            (await caregiver.PostIdempotentAsync($"{s.F}/children/{s.Ela}/screen-time/stop", null)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
            (await caregiver.GetAsync($"{s.F}/children/{s.Ela}/device-screen")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
            (await caregiver.GetAsync($"{s.F}/screen-time")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        }
        finally
        {
            await s.Parent.PostIdempotentAsync($"{s.F}/children/{s.Ela}/screen-time/stop", null);
            api.Clock.Advance(TimeSpan.FromHours(-2));
        }
    }

    [Fact]
    public async Task The_childs_phone_cannot_unlock_itself_or_reach_a_sibling()
    {
        var s = await FamilyAsync();
        await s.Parent.PutAsJsonAsync($"{s.F}/children/{s.Ela}/screen-time/goal", new { dailyMinutes = 30 });
        (await Report(s.Kid, 31 * 60)).Locked.Should().BeTrue();
        (await Report(s.Kid, 0)).Locked.Should().BeTrue("a lower report never lowers the total");
        (await s.Kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = -100_000 })).StatusCode.Should().Be(HttpStatusCode.BadRequest);

        // Parent-only routes with the child's device key: not a family member.
        (await s.Kid.PostAsJsonAsync($"{s.F}/children/{s.Ela}/screen-bonus", new { minutes = 60 })).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
        (await s.Kid.PutAsJsonAsync($"{s.F}/children/{s.Ela}/screen-time/goal", new { dailyMinutes = 300 })).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
        (await s.Kid.PutAsJsonAsync($"{s.F}/children/{s.Ela}/apps/com.roblox.client", new { rule = "Allowed" })).StatusCode.Should().Be(HttpStatusCode.Unauthorized);

        // Asking repeatedly does not add time; only a parent's yes does.
        await s.Kid.PostAsJsonAsync("/api/v1/child/screen/request", new { minutes = 60 });
        await s.Kid.PostAsJsonAsync("/api/v1/child/screen/request", new { minutes = 60 });
        (await s.Kid.GetFromJsonAsync<ChildScreenStatusBody>("/api/v1/child/screen"))!.Should().Match<ChildScreenStatusBody>(x => x.Locked && x.BonusMinutes == 0);

        // Ela's reports never count for Deniz.
        (await s.Parent.GetFromJsonAsync<ChildScreenStatusBody>($"{s.F}/children/{s.Deniz}/device-screen"))!.UsedSeconds.Should().Be(0);
    }

    [Fact]
    public async Task The_parents_timer_locks_the_tablet_even_when_the_tablet_reports_nothing()
    {
        var s = await FamilyAsync();
        await s.Parent.PutAsJsonAsync($"{s.F}/children/{s.Ela}/screen-time/goal", new { dailyMinutes = 10 });
        await s.Parent.PostIdempotentAsync($"{s.F}/children/{s.Ela}/screen-time/start", null);
        api.Clock.Advance(TimeSpan.FromMinutes(11));
        try
        {
            (await Report(s.Kid, 0)).Locked.Should().BeTrue();
        }
        finally
        {
            // Other tests run the family-wide goal job: leave no timer running.
            await s.Parent.PostIdempotentAsync($"{s.F}/children/{s.Ela}/screen-time/stop", null);
            api.Clock.Advance(TimeSpan.FromMinutes(-11));
        }
    }

    [Fact]
    public async Task Two_parents_at_once_both_count()
    {
        var s = await FamilyAsync();
        await s.Parent.PutAsJsonAsync($"{s.F}/children/{s.Ela}/screen-time/goal", new { dailyMinutes = 30 });
        (await Report(s.Kid, 31 * 60)).Locked.Should().BeTrue();

        var bonuses = await Task.WhenAll(
            s.Parent.PostAsJsonAsync($"{s.F}/children/{s.Ela}/screen-bonus", new { minutes = 15 }),
            s.Partner.PostAsJsonAsync($"{s.F}/children/{s.Ela}/screen-bonus", new { minutes = 15 }));
        bonuses.Should().OnlyContain(r => r.StatusCode == HttpStatusCode.OK);
        (await s.Kid.GetFromJsonAsync<ChildScreenStatusBody>("/api/v1/child/screen"))!
            .Should().Match<ChildScreenStatusBody>(x => x.BonusMinutes == 30 && x.LimitMinutes >= 61 && x.LimitMinutes <= 62 && !x.Locked);

        // Both change the goal at the same moment: one wins, and the tablet and both parents see the same value.
        await Task.WhenAll(
            s.Parent.PutAsJsonAsync($"{s.F}/children/{s.Ela}/screen-time/goal", new { dailyMinutes = 20 }),
            s.Partner.PutAsJsonAsync($"{s.F}/children/{s.Ela}/screen-time/goal", new { dailyMinutes = 40 }));
        var device = (await s.Kid.GetFromJsonAsync<ChildScreenStatusBody>("/api/v1/child/screen"))!;
        device.GoalMinutes.Should().BeOneOf(20, 40);
        (await s.Partner.GetFromJsonAsync<ChildScreenStatusBody>($"{s.F}/children/{s.Ela}/device-screen"))!.GoalMinutes.Should().Be(device.GoalMinutes);
        device.Locked.Should().BeFalse("31 min used is under both 20+30 and 40+30");
    }

    [Fact]
    public async Task Another_family_cannot_change_our_childs_lock()
    {
        var s = await FamilyAsync();
        var stranger = await api.SignInAsync(Email(), "Can");
        var other = (await (await stranger.PostIdempotentAsync("/api/v1/families", new { name = "Kaya" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var theirs = $"/api/v1/families/{other.Id}/children/{s.Ela}";
        var ours = $"{s.F}/children/{s.Ela}";
        foreach (var c in new[] { theirs, ours })
        {
            (await stranger.PostAsJsonAsync($"{c}/screen-bonus", new { minutes = 60 })).IsSuccessStatusCode.Should().BeFalse(c);
            (await stranger.PutAsJsonAsync($"{c}/screen-time/goal", new { dailyMinutes = 300 })).IsSuccessStatusCode.Should().BeFalse(c);
            (await stranger.PostIdempotentAsync($"{c}/screen-time/stop", null)).IsSuccessStatusCode.Should().BeFalse(c);
            (await stranger.PutAsJsonAsync($"{c}/apps/com.roblox.client", new { rule = "Allowed" })).IsSuccessStatusCode.Should().BeFalse(c);
        }
    }

    [Fact]
    public async Task A_new_day_in_the_familys_time_zone_starts_fresh()
    {
        var s = await FamilyAsync();
        await s.Parent.PutAsJsonAsync($"{s.F}/children/{s.Ela}/screen-time/goal", new { dailyMinutes = 30 });
        (await Report(s.Kid, 31 * 60)).Locked.Should().BeTrue();
        await s.Parent.PostAsJsonAsync($"{s.F}/children/{s.Ela}/screen-bonus", new { minutes = 15 });
        var today = (await s.Kid.GetFromJsonAsync<ChildScreenStatusBody>("/api/v1/child/screen"))!.Day;

        api.Clock.Advance(TimeSpan.FromDays(1));
        try
        {
            // The phone's counter restarts at midnight; yesterday's minutes and extra time do not carry over.
            var fresh = await Report(s.Kid, 5 * 60);
            fresh.Day.Should().Be(today.AddDays(1));
            fresh.Should().Match<ChildScreenStatusBody>(x => !x.Locked && x.BonusMinutes == 0 && x.LimitMinutes == 30 && x.UsedSeconds == 5 * 60);
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromDays(-1));
        }
    }
}
