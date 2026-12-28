using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.ChildMode;
using Hally.Api.Features.Notifications;
using Hally.Domain.ChildMode;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record PairingCodeBody(string Code, DateTimeOffset ExpiresAt);
public record ChildProfileBody(Guid Id, string FirstName, string Color, bool HasPhoto);
public record PairResultBody(string Token, Guid FamilyId, ChildProfileBody Child, string Kind = "Child");
public record ChildItemBody(Guid Id, string Kind, string Title, int Cherries, string State);
public record ChildRewardBody(Guid Id, string Title, int Cost, int? ScreenMinutes);
public record ChildScreenStatusBody(DateOnly Day, int? GoalMinutes, int BonusMinutes, int? LimitMinutes, int UsedSeconds, bool Locked);

public record DeviceScreenBody(int Devices, DateTimeOffset? LastReportAt, int IosDevices = 0);
public record AppRuleBody(string Package, string Rule);
public record AppRulesBody(List<AppRuleBody> Rules);
public record WebRulesBody(bool Safe, bool AllowListOnly, List<string> Blocked, List<string> Allowed);
public record AppRulesWithWebBody(List<AppRuleBody> Rules, WebRulesBody Web);
public record SiteBody(Guid Id, string Domain, bool Allowed);
public record WebBody(bool Safe, bool AllowListOnly, List<SiteBody> Sites);
public record ChildAppBody(string Package, string Label, string Rule, bool Pending, int TodaySeconds);
public record ChildHomeBody(ChildProfileBody Child, string FamilyName, int Balance, int WeekCherries, int StreakDays, int NextBonusIn,
    bool RequireApproval, List<ChildItemBody> Today, List<ChildRewardBody> Rewards, ChildScreenStatusBody Screen, string? TodayMood = null,
    int Earned = 0, List<string>? Badges = null, string? OfflineKey = null);
public record ScreenCodeBody(string Code, int Minutes);
public record ClaimBody(Guid Id, Guid ChildId, string ChildName, string Kind, string Title, int Cherries, DateOnly Day);
public record ChildDeviceBody(Guid Id, string? Name, string? Platform = null);

[Collection(ApiCollection.Name)]
public class ChildModeTests(HallyApiFactory api)
{
    private async Task<(HttpClient Parent, Guid FamilyId, Guid ChildId, HttpClient Kid, string Token)> PairedAsync()
    {
        var parent = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = TestZones.Daytime(api.Clock) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var child = (await (await parent.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = "Ela" }))
            .Content.ReadFromJsonAsync<ChildBody>())!;

        var code = (await (await parent.PostAsync($"/api/v1/families/{family.Id}/children/{child.Id}/pairing-code", null))
            .Content.ReadFromJsonAsync<PairingCodeBody>())!;
        code.Code.Should().MatchRegex("^[0-9]{6}$");

        var anon = api.CreateClient();
        var res = await anon.PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code, deviceName = "Ela'nın telefonu" });
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        var paired = (await res.Content.ReadFromJsonAsync<PairResultBody>())!;
        paired.Child.FirstName.Should().Be("Ela");

        // A code works once.
        (await anon.PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        return (parent, family.Id, child.Id, kid, paired.Token);
    }

    [Fact]
    public async Task The_parents_see_an_ipad_whose_controls_are_android_only()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        var f = $"/api/v1/families/{familyId}";

        // An app from before the header: platform unknown, no note.
        (await kid.GetAsync("/api/v1/child/home")).EnsureSuccessStatusCode();
        (await parent.GetFromJsonAsync<List<ChildDeviceBody>>($"{f}/children/{childId}/devices"))!.Single().Platform.Should().BeNull();

        kid.DefaultRequestHeaders.Add("X-Hally-Platform", "ios");
        (await kid.GetAsync("/api/v1/child/home")).EnsureSuccessStatusCode();
        (await parent.GetFromJsonAsync<List<ChildDeviceBody>>($"{f}/children/{childId}/devices"))!.Single().Platform.Should().Be("ios");
        var screen = (await parent.GetFromJsonAsync<DeviceScreenBody>($"{f}/children/{childId}/device-screen"))!;
        screen.Devices.Should().Be(1);
        screen.IosDevices.Should().Be(1);

        // Anything else is ignored.
        kid.DefaultRequestHeaders.Remove("X-Hally-Platform");
        kid.DefaultRequestHeaders.Add("X-Hally-Platform", "windows");
        (await kid.GetAsync("/api/v1/child/home")).EnsureSuccessStatusCode();
        (await parent.GetFromJsonAsync<List<ChildDeviceBody>>($"{f}/children/{childId}/devices"))!.Single().Platform.Should().Be("ios");
    }

    [Fact]
    public async Task A_child_phone_reaches_only_child_endpoints()
    {
        var (parent, familyId, childId, kid, token) = await PairedAsync();

        (await kid.GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.OK);
        (await kid.GetAsync("/api/v1/me")).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
        (await kid.GetAsync($"/api/v1/families/{familyId}")).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
        // A parent's token does not open child endpoints, and nobody gets in without a device.
        (await parent.GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
        (await api.CreateClient().GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.Unauthorized);

        var devices = await parent.GetFromJsonAsync<List<ChildDeviceBody>>($"/api/v1/families/{familyId}/children/{childId}/devices");
        var device = devices.Should().ContainSingle().Subject;
        device.Name.Should().Be("Ela'nın telefonu");
        (await parent.DeleteAsync($"/api/v1/families/{familyId}/children/{childId}/devices/{device.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await kid.GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
    }

    [Fact]
    public async Task A_parent_pin_takes_the_phone_out_of_child_mode()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        var f = $"/api/v1/families/{familyId}";

        // Without a PIN the phone cannot leave on its own.
        var res = await kid.PostAsJsonAsync("/api/v1/child/exit", new { pin = "1234" });
        res.StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await res.Content.ReadAsStringAsync()).Should().Contain("child.exit_no_pin");

        (await parent.GetFromJsonAsync<Dictionary<string, object>>($"{f}/child-mode"))!["hasExitPin"].ToString().Should().Be("False");
        (await parent.PutAsJsonAsync($"{f}/child-mode/exit-pin", new { pin = "12a4" })).StatusCode.Should().Be(HttpStatusCode.BadRequest);
        (await parent.PutAsJsonAsync($"{f}/child-mode/exit-pin", new { pin = "2580" })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await parent.GetFromJsonAsync<Dictionary<string, object>>($"{f}/child-mode"))!["hasExitPin"].ToString().Should().Be("True");
        // The approval switch keeps the PIN.
        (await parent.PutAsJsonAsync($"{f}/child-mode", new { requireApproval = false })).StatusCode.Should().Be(HttpStatusCode.OK);

        await using (var scope = api.Services.CreateAsyncScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            var hash = await db.Families.Where(x => x.Id == familyId).Select(x => x.ChildExitPinHash).SingleAsync();
            hash.Should().StartWith("v1.").And.NotContain("2580");
        }

        res = await kid.PostAsJsonAsync("/api/v1/child/exit", new { pin = "1111" });
        res.StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        var body = await res.Content.ReadAsStringAsync();
        body.Should().Contain("child.exit_pin_wrong").And.Contain("\"triesLeft\":4");
        (await kid.GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.OK);

        (await kid.PostAsJsonAsync("/api/v1/child/exit", new { pin = "2580" })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await kid.GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
        (await parent.GetFromJsonAsync<List<ChildDeviceBody>>($"{f}/children/{childId}/devices")).Should().BeEmpty();
    }

    [Fact]
    public async Task Five_wrong_pins_make_the_phone_wait()
    {
        var (parent, familyId, _, kid, _) = await PairedAsync();
        await parent.PutAsJsonAsync($"/api/v1/families/{familyId}/child-mode/exit-pin", new { pin = "2580" });

        for (var i = 0; i < 4; i++)
        {
            (await (await kid.PostAsJsonAsync("/api/v1/child/exit", new { pin = "0000" })).Content.ReadAsStringAsync()).Should().Contain("child.exit_pin_wrong");
        }

        (await (await kid.PostAsJsonAsync("/api/v1/child/exit", new { pin = "0000" })).Content.ReadAsStringAsync()).Should().Contain("child.exit_blocked");
        // Even the right PIN waits now.
        (await (await kid.PostAsJsonAsync("/api/v1/child/exit", new { pin = "2580" })).Content.ReadAsStringAsync()).Should().Contain("child.exit_blocked");

        api.Clock.Advance(TimeSpan.FromMinutes(16));
        try
        {
            (await kid.PostAsJsonAsync("/api/v1/child/exit", new { pin = "2580" })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromMinutes(-16));
        }
    }

    [Fact]
    public async Task Cherries_land_after_a_parent_approves()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        var f = $"/api/v1/families/{familyId}";
        var chore = (await (await parent.PostAsJsonAsync($"{f}/chores", new { title = "Odanı topla", points = 5 })).Content.ReadFromJsonAsync<ChoreBody>())!;
        var habit = (await (await parent.PostAsJsonAsync($"{f}/habits", new { childId, title = "Diş fırçalama" })).Content.ReadFromJsonAsync<HabitsBody>())!.Habits.Single();

        var home = (await kid.GetFromJsonAsync<ChildHomeBody>("/api/v1/child/home"))!;
        home.RequireApproval.Should().BeTrue();
        home.Today.Select(i => (i.Title, i.Cherries, i.State)).Should().Equal(("Odanı topla", 5, "Todo"), ("Diş fırçalama", 1, "Todo"));

        home = (await (await kid.PostAsync($"/api/v1/child/chores/{chore.Id}/done", null)).Content.ReadFromJsonAsync<ChildHomeBody>())!;
        await kid.PostAsync($"/api/v1/child/chores/{chore.Id}/done", null); // a double tap changes nothing
        home = (await (await kid.PostAsync($"/api/v1/child/habits/{habit.Id}/done", null)).Content.ReadFromJsonAsync<ChildHomeBody>())!;
        home.Today.Select(i => i.State).Should().Equal("Pending", "Pending");
        home.Balance.Should().Be(0);

        var claims = (await parent.GetFromJsonAsync<List<ClaimBody>>($"{f}/claims"))!;
        claims.Select(c => (c.ChildName, c.Title, c.Cherries)).Should().Equal(("Ela", "Odanı topla", 5), ("Ela", "Diş fırçalama", 1));
        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            (await db.Notifications.CountAsync(n => n.FamilyId == familyId && n.Kind == Domain.Notifications.NotificationKind.ChildClaim)).Should().Be(2);
        }

        (await parent.PostAsync($"{f}/claims/{claims[0].Id}/approve", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        var left = (await (await parent.PostAsync($"{f}/claims/{claims[1].Id}/reject", null)).Content.ReadFromJsonAsync<List<ClaimBody>>())!;
        left.Should().BeEmpty();
        (await parent.PostAsync($"{f}/claims/{claims[1].Id}/approve", null)).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        home = (await kid.GetFromJsonAsync<ChildHomeBody>("/api/v1/child/home"))!;
        home.Balance.Should().Be(5);
        home.StreakDays.Should().Be(1);
        home.Today.Select(i => i.State).Should().Equal("Done", "Todo"); // a rejected one can be tried again

        // The parents' chore board shows the same cherries.
        var board = (await parent.GetFromJsonAsync<PointsBoardBody>($"{f}/points"))!;
        board.Children.Single().Balance.Should().Be(5);

        // Without approval the cherry comes at once, and the habit is ticked for the parents too.
        await parent.PutAsJsonAsync($"{f}/child-mode", new { requireApproval = false });
        home = (await (await kid.PostAsync($"/api/v1/child/habits/{habit.Id}/done", null)).Content.ReadFromJsonAsync<ChildHomeBody>())!;
        home.Balance.Should().Be(6);
        home.Earned.Should().Be(6);
        home.Badges.Should().Equal("first_cherry");
        home.Today.Select(i => i.State).Should().Equal("Done", "Done");
        var habits = (await parent.GetFromJsonAsync<HabitsBody>($"{f}/habits"))!;
        habits.Habits.Single().DoneToday.Should().BeTrue();
    }

    [Fact]
    public async Task The_child_device_hears_about_new_limits_and_extra_minutes_and_the_parents_timer_counts()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        var f = $"/api/v1/families/{familyId}";
        var token = $"kid-{Guid.NewGuid():N}";
        (await kid.PutAsJsonAsync("/api/v1/child/push-token", new { token })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        List<PushMessage> Sent()
        {
            lock (api.Push.Sent)
            {
                return api.Push.Sent.Where(p => p.Token == token).Select(p => p.Message).ToList();
            }
        }

        await parent.PutAsJsonAsync($"{f}/children/{childId}/screen-time/goal", new { dailyMinutes = 90 });
        var push = Sent().Should().ContainSingle().Subject;
        push.Data["kind"].Should().Be("ChildScreen");
        push.Title.Should().Be("Ekran süren değişti");
        push.Body.Should().Be("Ayşe günlük ekran süreni 1 sa 30 dk yaptı. Bugün 1 sa 30 dk kaldı.");

        // The same goal again tells nobody.
        await parent.PutAsJsonAsync($"{f}/children/{childId}/screen-time/goal", new { dailyMinutes = 90 });
        Sent().Should().HaveCount(1);

        // The parents' timer counted more than the tablet saw (say, the TV): the larger total locks the tablet.
        await kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = 10 * 60 });
        (await parent.PostAsJsonAsync($"{f}/children/{childId}/screen-time/entries", new { minutes = 95 })).EnsureSuccessStatusCode();
        var screen = (await (await kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = 11 * 60 })).Content.ReadFromJsonAsync<ChildScreenStatusBody>())!;
        screen.Locked.Should().BeTrue();
        screen.UsedSeconds.Should().Be(95 * 60);

        screen = (await (await parent.PostAsJsonAsync($"{f}/children/{childId}/screen-bonus", new { minutes = 30 })).Content.ReadFromJsonAsync<ChildScreenStatusBody>())!;
        screen.Locked.Should().BeFalse();
        Sent().Last().Title.Should().Be("+30 dk ekstra süre 🎉");
        Sent().Last().Body.Should().Be("Ayşe sana bugün için 30 dk daha verdi.");

        // The parents see that the tablet's lock reports.
        var device = (await parent.GetFromJsonAsync<DeviceScreenBody>($"{f}/children/{childId}/device-screen"))!;
        device.Devices.Should().Be(1);
        device.LastReportAt.Should().NotBeNull();

        await parent.PutAsJsonAsync($"{f}/children/{childId}/screen-time/goal", new { dailyMinutes = (int?)null });
        Sent().Last().Body.Should().Be("Ayşe ekran süresi sınırını kaldırdı.");
    }

    [Fact]
    public async Task A_code_used_without_internet_becomes_extra_time_once_the_device_is_online_again()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        var f = $"/api/v1/families/{familyId}/children/{childId}";
        async Task<ChildScreenStatusBody> Report(int minutes, params object[] codes)
        {
            var res = await kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = minutes * 60, codes });
            res.StatusCode.Should().Be(HttpStatusCode.OK);
            return (await res.Content.ReadFromJsonAsync<ChildScreenStatusBody>())!;
        }

        await parent.PutAsJsonAsync($"{f}/screen-time/goal", new { dailyMinutes = 60 });
        (await Report(62)).Locked.Should().BeTrue();
        var home = (await kid.GetFromJsonAsync<ChildHomeBody>("/api/v1/child/home"))!;

        var first = (await (await parent.PostAsJsonAsync($"{f}/screen-code", new { minutes = 30 })).Content.ReadFromJsonAsync<ScreenCodeBody>())!;
        var second = (await (await parent.PostAsJsonAsync($"{f}/screen-code", new { minutes = 30 })).Content.ReadFromJsonAsync<ScreenCodeBody>())!;
        // The device can work the same codes out on its own.
        first.Code.Should().Be(ScreenCodes.Compute(home.OfflineKey!, home.Screen.Day, 30, 0));
        second.Code.Should().Be(ScreenCodes.Compute(home.OfflineKey!, home.Screen.Day, 30, 1));
        // Made but not used: nothing given yet.
        (await Report(62)).BonusMinutes.Should().Be(0);

        // Typed at 62 minutes, reported at 80: the child got 30 minutes from 62 on, not from 80 on.
        var used = new { code = first.Code, usedSeconds = 62 * 60 };
        var screen = await Report(80, used);
        screen.Locked.Should().BeFalse();
        screen.BonusMinutes.Should().Be(30);
        screen.LimitMinutes.Should().Be(92);
        // The app and the lock both report it, and a made-up code gives nothing.
        (await Report(80, used, new { code = "000000", usedSeconds = 0 })).LimitMinutes.Should().Be(92);

        // Another family's parent and odd amounts are refused.
        var stranger = (await PairedAsync()).Item1;
        (await stranger.PostAsJsonAsync($"{f}/screen-code", new { minutes = 30 })).IsSuccessStatusCode.Should().BeFalse();
        (await parent.PostAsJsonAsync($"{f}/screen-code", new { minutes = 45 })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
    }

    [Fact]
    public void Offline_codes_match_the_ones_the_app_computes()
    {
        // The same numbers are in mobile/test/offline_code_test.dart.
        var key = Convert.ToBase64String(Enumerable.Range(0, 32).Select(i => (byte)i).ToArray());
        ScreenCodes.Compute(key, new DateOnly(2026, 12, 23), 30, 0).Should().Be("141175");
    }

    [Fact]
    public async Task Apps_named_on_an_ipad_show_their_time_to_the_parents_who_can_close_them()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        await parent.MakePlusAsync(familyId);
        var f = $"/api/v1/families/{familyId}/children/{childId}";
        async Task<List<AppRuleBody>> Report(params object[] apps)
        {
            var res = await kid.PostAsJsonAsync("/api/v1/child/apps/named", new { apps });
            res.StatusCode.Should().Be(HttpStatusCode.OK);
            return (await res.Content.ReadFromJsonAsync<AppRulesBody>())!.Rules;
        }

        // YouTube is already in the iPad's "always closed" pick, so it arrives closed; the game is open.
        (await Report(new { id = "a1", label = "Roblox", seconds = 300 }, new { id = "b2", label = "YouTube", seconds = 0, rule = "Blocked" }))
            .Should().ContainSingle().Which.Should().Be(new AppRuleBody("b2", "Blocked"));
        var list = (await parent.GetFromJsonAsync<List<ChildAppBody>>($"{f}/apps"))!;
        list.Should().HaveCount(2).And.OnlyContain(a => !a.Pending);
        list[0].Should().Match<ChildAppBody>(a => a.Label == "Roblox" && a.TodaySeconds == 300 && a.Rule == "Allowed");

        // A later app doesn't wait for a decision either, and nobody gets a "new app" notification.
        await Report(new { id = "a1", label = "Roblox", seconds = 600 }, new { id = "b2", label = "YouTube", seconds = 0 }, new { id = "c3", label = "Minecraft", seconds = 0 });
        list = (await parent.GetFromJsonAsync<List<ChildAppBody>>($"{f}/apps"))!;
        list.Single(a => a.Label == "Minecraft").Should().Match<ChildAppBody>(a => !a.Pending && a.Rule == "Allowed");
        list.Single(a => a.Label == "YouTube").Rule.Should().Be("Blocked", "a report without a rule keeps the parents' choice");
        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            (await db.Notifications.AnyAsync(n => n.FamilyId == familyId && n.Kind == Domain.Notifications.NotificationKind.ChildAppInstalled)).Should().BeFalse();
        }

        // The parent closes the game on their own phone; the iPad hears it with its own id.
        var roblox = list.Single(a => a.Label == "Roblox").Package;
        (await parent.PutAsJsonAsync($"{f}/apps/{roblox}", new { rule = "Blocked" })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await Report(new { id = "a1", label = "Roblox", seconds = 600 }, new { id = "b2", label = "YouTube", seconds = 0 }))
            .Should().BeEquivalentTo([new AppRuleBody("a1", "Blocked"), new AppRuleBody("b2", "Blocked")]);

        // The child's Android tablet has its own list: neither device removes or enforces the other's apps.
        var tablet = (await (await kid.PostAsJsonAsync("/api/v1/child/apps", new { apps = new[] { new { package = "com.duolingo", label = "Duolingo", seconds = 0 } } }))
            .Content.ReadFromJsonAsync<AppRulesBody>())!;
        tablet.Rules.Should().BeEmpty();
        (await parent.GetFromJsonAsync<List<ChildAppBody>>($"{f}/apps"))!.Select(a => a.Label).Should().BeEquivalentTo("Roblox", "YouTube", "Duolingo");

        // An empty list means the parent took the last one off; an unpaired iPad's apps go too.
        await Report();
        (await parent.GetFromJsonAsync<List<ChildAppBody>>($"{f}/apps"))!.Should().ContainSingle(a => a.Label == "Duolingo");
        await Report(new { id = "a1", label = "Roblox", seconds = 0 });
        var device = (await parent.GetFromJsonAsync<List<ChildDeviceBody>>($"{f}/devices"))!.Single();
        (await parent.DeleteAsync($"{f}/devices/{device.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await parent.GetFromJsonAsync<List<ChildAppBody>>($"{f}/apps"))!.Should().ContainSingle(a => a.Label == "Duolingo");

        (await kid.PostAsJsonAsync("/api/v1/child/apps/named", new { apps = Array.Empty<object>() })).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
    }

    [Fact]
    public async Task Apps_found_first_are_allowed_new_ones_wait_blocked_and_a_yes_to_the_childs_ask_opens_them()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        await parent.MakePlusAsync(familyId);
        var f = $"/api/v1/families/{familyId}";
        var token = $"kid-{Guid.NewGuid():N}";
        await kid.PutAsJsonAsync("/api/v1/child/push-token", new { token });

        // The first report is the tablet as the parents handed it over: everything allowed, nobody is told.
        var rules = (await (await kid.PostAsJsonAsync("/api/v1/child/apps", new
        {
            apps = new[] { new { package = "com.google.android.youtube", label = "YouTube", seconds = 600 }, new { package = "com.duolingo", label = "Duolingo", seconds = 60 } },
        })).Content.ReadFromJsonAsync<AppRulesBody>())!;
        rules.Rules.Should().BeEmpty();

        // Later Roblox appears: blocked until a parent decides, and the parents hear about it once.
        for (var i = 0; i < 2; i++)
        {
            rules = (await (await kid.PostAsJsonAsync("/api/v1/child/apps", new
            {
                apps = new[]
                {
                    new { package = "com.google.android.youtube", label = "YouTube", seconds = 900 },
                    new { package = "com.duolingo", label = "Duolingo", seconds = 60 },
                    new { package = "com.roblox.client", label = "Roblox", seconds = 0 },
                },
            })).Content.ReadFromJsonAsync<AppRulesBody>())!;
        }

        rules.Rules.Should().ContainSingle().Which.Should().Be(new AppRuleBody("com.roblox.client", "Blocked"));
        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            var note = await db.Notifications.SingleAsync(n => n.FamilyId == familyId && n.Kind == Domain.Notifications.NotificationKind.ChildAppInstalled);
            note.Title.Should().Be("Ela: yeni uygulama Roblox");
        }

        var list = (await parent.GetFromJsonAsync<List<ChildAppBody>>($"{f}/children/{childId}/apps"))!;
        list.Select(a => a.Label).Should().Equal("Roblox", "YouTube", "Duolingo");
        list[0].Pending.Should().BeTrue();
        list[1].TodaySeconds.Should().Be(900);

        // Duolingo doesn't count and opens after the time is up; the tablet hears about it.
        list = (await (await parent.PutAsJsonAsync($"{f}/children/{childId}/apps/com.duolingo", new { rule = "Free" })).Content.ReadFromJsonAsync<List<ChildAppBody>>())!;
        list.Single(a => a.Package == "com.duolingo").Rule.Should().Be("Free");
        lock (api.Push.Sent)
        {
            api.Push.Sent.Last(p => p.Token == token).Message.Body.Should().Be("Ayşe Duolingo uygulamasını serbest bıraktı: süre dolsa da açılır, süreye sayılmaz.");
        }

        // Ela asks for Roblox on the lock page; a yes opens it.
        (await kid.PostAsJsonAsync("/api/v1/child/apps/ask", new { package = "com.roblox.client" })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await kid.PostAsJsonAsync("/api/v1/child/apps/ask", new { package = "com.roblox.client" })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        var ask = (await parent.GetFromJsonAsync<List<AskBody>>($"{f}/asks"))!.Should().ContainSingle().Subject;
        ask.Title.Should().Be("Roblox açılsın mı?");
        (await parent.PostAsJsonAsync($"{f}/asks/{ask.Id}/answer", new { yes = true })).EnsureSuccessStatusCode();
        rules = (await kid.GetFromJsonAsync<AppRulesBody>("/api/v1/child/apps"))!;
        rules.Rules.Should().ContainSingle().Which.Should().Be(new AppRuleBody("com.duolingo", "Free"));

        // An uninstalled app leaves the list.
        await kid.PostAsJsonAsync("/api/v1/child/apps", new { apps = new[] { new { package = "com.duolingo", label = "Duolingo", seconds = 60 } } });
        (await parent.GetFromJsonAsync<List<ChildAppBody>>($"{f}/children/{childId}/apps"))!.Should().ContainSingle();
        (await parent.PutAsJsonAsync($"{f}/children/{childId}/apps/com.roblox.client", new { rule = "Allowed" })).StatusCode.Should().Be(HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task Parents_set_the_site_filter_the_device_gets_it_and_settings_open_with_the_parent_pin()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        await parent.MakePlusAsync(familyId);
        var f = $"/api/v1/families/{familyId}";

        // Harmful sites are blocked from the start.
        var web = (await parent.GetFromJsonAsync<WebBody>($"{f}/children/{childId}/web"))!;
        web.Safe.Should().BeTrue();
        web.AllowListOnly.Should().BeFalse();

        web = (await (await parent.PostAsJsonAsync($"{f}/children/{childId}/web/sites", new { domain = "https://www.TikTok.com/@x", allowed = false })).Content.ReadFromJsonAsync<WebBody>())!;
        web.Sites.Should().ContainSingle().Which.Domain.Should().Be("tiktok.com");
        (await parent.PostAsJsonAsync($"{f}/children/{childId}/web/sites", new { domain = "not a site", allowed = false })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        web = (await (await parent.PostAsJsonAsync($"{f}/children/{childId}/web/sites", new { domain = "eba.gov.tr", allowed = true })).Content.ReadFromJsonAsync<WebBody>())!;
        web = (await (await parent.PutAsJsonAsync($"{f}/children/{childId}/web", new { safe = true, allowListOnly = true })).Content.ReadFromJsonAsync<WebBody>())!;
        web.AllowListOnly.Should().BeTrue();

        var rules = (await kid.GetFromJsonAsync<AppRulesWithWebBody>("/api/v1/child/apps"))!;
        rules.Web.Should().BeEquivalentTo(new WebRulesBody(true, true, ["tiktok.com"], ["eba.gov.tr"]));

        web = (await (await parent.DeleteAsync($"{f}/children/{childId}/web/sites/{web.Sites.Single(s => s.Domain == "tiktok.com").Id}")).Content.ReadFromJsonAsync<WebBody>())!;
        web.Sites.Should().ContainSingle();

        // Settings on the device open with the family PIN.
        (await kid.PostAsJsonAsync("/api/v1/child/pin-check", new { pin = "1234" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        await parent.PutAsJsonAsync($"{f}/child-mode/exit-pin", new { pin = "4321" });
        (await kid.PostAsJsonAsync("/api/v1/child/pin-check", new { pin = "1234" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await kid.PostAsJsonAsync("/api/v1/child/pin-check", new { pin = "4321" })).StatusCode.Should().Be(HttpStatusCode.NoContent);

        // Turning the filter off on the device tells the parents once a day.
        (await kid.PostAsJsonAsync("/api/v1/child/protection-off", new { what = "web" })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        await kid.PostAsJsonAsync("/api/v1/child/protection-off", new { what = "web" });
        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var notes = await db.Notifications.Where(n => n.FamilyId == familyId && n.Kind == Domain.Notifications.NotificationKind.ChildProtectionOff).ToListAsync();
        notes.Should().ContainSingle().Which.Title.Should().Be("Ela: site filtresi kapandı");
    }

    [Fact]
    public async Task Parents_hear_when_a_locked_device_goes_quiet_or_loses_Hally()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        var token = $"tok-{Guid.NewGuid():N}";
        await kid.PutAsJsonAsync("/api/v1/child/push-token", new { token });
        await kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = 60 });
        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        // Noon for this family, whatever the shared clock says.
        var now = api.Clock.GetUtcNow();
        var zone = TimeZoneInfo.GetSystemTimeZones().First(z => z.HasIanaId && TimeZoneInfo.ConvertTime(now, z).Hour == 12).Id;
        await db.Families.Where(f => f.Id == familyId).ExecuteUpdateAsync(s => s.SetProperty(f => f.TimeZoneId, zone));

        async Task<List<string>> Run(TimeSpan quiet, string? pushToken = null)
        {
            await db.ChildDevices.Where(d => d.ChildId == childId).ExecuteUpdateAsync(s => s.SetProperty(d => d.LastSeenAt, now - quiet));
            if (pushToken != null)
            {
                await db.ChildDevices.Where(d => d.ChildId == childId).ExecuteUpdateAsync(s => s.SetProperty(d => d.PushToken, pushToken).SetProperty(d => d.CreatedAt, now - TimeSpan.FromDays(3)));
            }

            using var run = api.Services.CreateScope();
            await run.ServiceProvider.GetRequiredService<ChildSilenceJob>().RunAsync(CancellationToken.None);
            return await db.Notifications.AsNoTracking().Where(n => n.FamilyId == familyId && n.Kind == Domain.Notifications.NotificationKind.ChildDeviceSilent)
                .OrderBy(n => n.CreatedAt).Select(n => n.Title).ToListAsync();
        }

        int Asked()
        {
            lock (api.Push.Sent)
            {
                return api.Push.Sent.Count(s => s.Token == token && s.Message.Silent);
            }
        }

        (await Run(TimeSpan.FromMinutes(5))).Should().BeEmpty();
        Asked().Should().Be(0, "a device heard a moment ago is not asked");
        (await Run(TimeSpan.FromHours(1))).Should().BeEmpty("an idle iPad is only asked to answer");
        Asked().Should().Be(1);
        (await Run(TimeSpan.FromHours(4))).Should().Equal("Ela: cihaza ulaşılamıyor");
        (await Run(TimeSpan.FromHours(4))).Should().ContainSingle("one notice per silence");
        (await Run(TimeSpan.FromHours(1), $"dead-{Guid.NewGuid():N}")).Should().HaveCount(2).And.Contain("Ela: Hally silinmiş olabilir");
        (await Run(TimeSpan.FromHours(5))).Should().HaveCount(2, "the removal was already told");

        // Screen Time access turned off on the iPad.
        (await kid.PostAsJsonAsync("/api/v1/child/protection-off", new { what = "screen" })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await Run(TimeSpan.FromMinutes(1))).Should().HaveCount(3).And.Contain("Ela: Ekran Süresi izni kapandı");
    }

    [Fact]
    public async Task Parents_see_the_time_the_childs_phone_counted()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        var c = $"/api/v1/families/{familyId}/children/{childId}";
        await parent.PostAsJsonAsync($"{c}/screen-time/entries", new { minutes = 5 });
        await kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = 20 * 60 });

        // The child's card, the screen time page and the week show the phone's 20 minutes, not the timer's 5.
        var insights = (await (await parent.GetAsync($"{c}/insights")).Content.ReadFromJsonAsync<ChildInsightsBody>())!;
        insights.Days[^1].ScreenMinutes.Should().Be(20);
        var today = (await (await parent.GetAsync($"/api/v1/families/{familyId}/screen-time")).Content.ReadFromJsonAsync<ScreenTodayBody>())!;
        var status = today.Children.Should().ContainSingle().Subject;
        status.TodaySeconds.Should().Be(5 * 60);
        status.PhoneSeconds.Should().Be(20 * 60);
        var week = (await (await parent.GetAsync($"/api/v1/families/{familyId}/screen-time/week")).Content.ReadFromJsonAsync<ScreenWeekBody>())!;
        week.Children.Single().TotalSeconds.Should().Be(20 * 60);

        // When the timer counted more (a TV the phone doesn't see), the timer wins.
        await parent.PostAsJsonAsync($"{c}/screen-time/entries", new { minutes = 30 });
        insights = (await (await parent.GetAsync($"{c}/insights")).Content.ReadFromJsonAsync<ChildInsightsBody>())!;
        insights.Days[^1].ScreenMinutes.Should().Be(35);
    }

    [Fact]
    public async Task Screen_time_locks_and_extra_minutes_open_it_again()
    {
        var (parent, familyId, childId, kid, _) = await PairedAsync();
        var f = $"/api/v1/families/{familyId}";
        await parent.PutAsJsonAsync($"{f}/children/{childId}/screen-time/goal", new { dailyMinutes = 30 });

        var screen = (await (await kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = 20 * 60 })).Content.ReadFromJsonAsync<ChildScreenStatusBody>())!;
        screen.Locked.Should().BeFalse();
        screen.LimitMinutes.Should().Be(30);
        screen = (await (await kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = 31 * 60 })).Content.ReadFromJsonAsync<ChildScreenStatusBody>())!;
        screen.Locked.Should().BeTrue();
        // A late report never lowers the total.
        screen = (await (await kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = 60 })).Content.ReadFromJsonAsync<ChildScreenStatusBody>())!;
        screen.UsedSeconds.Should().Be(31 * 60);

        (await kid.PostAsJsonAsync("/api/v1/child/screen/request", new { minutes = 15 })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        await kid.PostAsJsonAsync("/api/v1/child/screen/request", new { minutes = 15 });
        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            (await db.Notifications.CountAsync(n => n.FamilyId == familyId && n.Kind == Domain.Notifications.NotificationKind.ChildAsk)).Should().Be(1);
            (await db.Notifications.CountAsync(n => n.FamilyId == familyId && n.Kind == Domain.Notifications.NotificationKind.ScreenTimeGoal)).Should().Be(1);
        }

        screen = (await (await parent.PostAsJsonAsync($"{f}/children/{childId}/screen-bonus", new { minutes = 15 })).Content.ReadFromJsonAsync<ChildScreenStatusBody>())!;
        screen.Should().Match<ChildScreenStatusBody>(s => s.BonusMinutes == 15 && s.LimitMinutes == 46 && !s.Locked);

        // Cherries buy screen time too.
        await parent.PutAsJsonAsync($"{f}/child-mode", new { requireApproval = false });
        var chore = (await (await parent.PostAsJsonAsync($"{f}/chores", new { title = "Sofrayı kur", points = 20 })).Content.ReadFromJsonAsync<ChoreBody>())!;
        var reward = (await (await parent.PostAsJsonAsync($"{f}/rewards", new { title = "15 dk ekstra", cost = 20, screenMinutes = 15 }))
            .Content.ReadFromJsonAsync<ChildRewardBody>())!;
        reward.ScreenMinutes.Should().Be(15);
        (await kid.PostAsync($"/api/v1/child/rewards/{reward.Id}/redeem", null)).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        await kid.PostAsync($"/api/v1/child/chores/{chore.Id}/done", null);
        var home = (await (await kid.PostAsync($"/api/v1/child/rewards/{reward.Id}/redeem", null)).Content.ReadFromJsonAsync<ChildHomeBody>())!;
        home.Balance.Should().Be(0);
        home.Screen.LimitMinutes.Should().Be(61);

        // A parent can spend them for the child on their own phone: the minutes count too, and the child's device hears it.
        var token = $"kid-{Guid.NewGuid():N}";
        await kid.PutAsJsonAsync("/api/v1/child/push-token", new { token });
        var extra = (await (await parent.PostAsJsonAsync($"{f}/chores", new { title = "Çiçekleri sula", points = 20 })).Content.ReadFromJsonAsync<ChoreBody>())!;
        await parent.PostAsync($"{f}/children/{childId}/chores/{extra.Id}/done", null);
        (await parent.PostAsync($"{f}/children/{childId}/rewards/{reward.Id}/redeem", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        screen = (await kid.GetFromJsonAsync<ChildScreenStatusBody>("/api/v1/child/screen"))!;
        screen.LimitMinutes.Should().Be(76);
        lock (api.Push.Sent)
        {
            api.Push.Sent.Where(p => p.Token == token).Should().ContainSingle().Which.Message.Data["kind"].Should().Be("ChildScreen");
        }
    }

    [Fact]
    public void Streak_counts_days_in_a_row_and_forgives_an_empty_today()
    {
        var today = new DateOnly(2026, 11, 25);
        var days = Enumerable.Range(1, 6).Select(i => today.AddDays(-i)).ToHashSet();
        CherryStreak.Length(days, today).Should().Be(6);
        days.Add(today);
        CherryStreak.Length(days, today).Should().Be(7);
        days.Remove(today.AddDays(-3));
        CherryStreak.Length(days, today).Should().Be(3);
        CherryStreak.Length(new HashSet<DateOnly>(), today).Should().Be(0);
    }
}
