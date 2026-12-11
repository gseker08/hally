using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Billing;
using Hally.Domain.Billing;
using Hally.Domain.ChildMode;
using Hally.Domain.Common;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record PlanLimitBody(string Code, string Trigger, int Limit);
public record PlusLimitsBody(int AssistantPerWeek, int LockDaysPerWeek, int BlockedApps, int BlockedSites, int AlbumPhotos, int VaultDocuments,
    bool WeeklyReport, bool CalendarSync, bool StrictDeviceControl);
public record PlusEntitlementBody(string Plan, PlusLimitsBody Limits, PlusUsageBody Usage);
public record PlusUsageBody(int AssistantThisWeek, int AlbumPhotos, int VaultDocuments);
public record FairUseBody(string Code, DateTimeOffset ResetsAt);
public record HeavyUseBody(int? HeavyUseNotice);
public record PausedScreenBody(bool Locked, bool LockPaused, int? LimitMinutes);

/// <summary>The Hally Plus package decided 2026-12-03: what the free plan limits and what it never does.</summary>
[Collection(ApiCollection.Name)]
public class PlusPackageTests(HallyApiFactory api)
{
    private async Task<(HttpClient Parent, Guid FamilyId, string F, Guid ChildId, HttpClient Kid)> PairedAsync()
    {
        var parent = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = TestZones.Daytime(api.Clock) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var child = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var code = (await (await parent.PostAsync($"{f}/children/{child.Id}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code, deviceName = "Tablet" }))
            .Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        return (parent, family.Id, f, child.Id, kid);
    }

    private static async Task ShouldNeedPlus(HttpResponseMessage res, string trigger)
    {
        res.StatusCode.Should().Be(HttpStatusCode.PaymentRequired);
        (await res.Content.ReadFromJsonAsync<PlanLimitBody>())!.Trigger.Should().Be(trigger);
    }

    [Fact]
    public async Task The_free_plan_shows_its_limits_and_plus_lifts_them()
    {
        var (parent, familyId, f, _, _) = await PairedAsync();
        var free = (await parent.GetFromJsonAsync<PlusEntitlementBody>($"{f}/entitlements"))!;
        free.Plan.Should().Be("Free");
        free.Limits.Should().Be(new PlusLimitsBody(15, 5, 5, 5, 50, 5, false, false, false));

        await parent.MakePlusAsync(familyId);
        var plus = (await parent.GetFromJsonAsync<PlusEntitlementBody>($"{f}/entitlements"))!;
        plus.Plan.Should().Be("Plus");
        plus.Limits.Should().Be(new PlusLimitsBody(0, 0, 0, 0, 0, 0, true, true, true));
    }

    [Fact]
    public async Task Hally_answers_fifteen_messages_a_week_on_the_free_plan()
    {
        var (parent, _, f, _, _) = await PairedAsync();
        for (var i = 0; i < 15; i++)
        {
            (await parent.PostIdempotentAsync($"{f}/assistant/messages", new { text = $"Merhaba {i}" })).StatusCode.Should().Be(HttpStatusCode.OK);
        }

        await ShouldNeedPlus(await parent.PostIdempotentAsync($"{f}/assistant/messages", new { text = "Bir tane daha" }), "assistant_limit");
        (await parent.GetFromJsonAsync<PlusEntitlementBody>($"{f}/entitlements"))!.Usage.AssistantThisWeek.Should().Be(15);
    }

    private async Task SeedMessagesAsync(Guid familyId, int count)
    {
        // Seeded: hundreds of round trips would only slow the suite down.
        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var conversation = await db.Conversations.FirstAsync(c => c.FamilyId == familyId);
        var now = api.Clock.GetUtcNow();
        for (var i = 0; i < count; i++)
        {
            db.ChatMessages.Add(new Hally.Domain.Assistant.ChatMessage(conversation.Id, familyId, Hally.Domain.Assistant.ChatRole.User, $"Soru {i}", now.AddSeconds(-i - 1)));
        }

        await db.SaveChangesAsync();
    }

    [Fact]
    public async Task Plus_gets_a_note_after_300_messages_a_month_and_keeps_going_until_a_hidden_1000()
    {
        var (parent, familyId, f, _, _) = await PairedAsync();
        await parent.MakePlusAsync(familyId);
        var first = (await (await parent.PostIdempotentAsync($"{f}/assistant/messages", new { text = "Merhaba" })).Content.ReadFromJsonAsync<HeavyUseBody>())!;
        first.HeavyUseNotice.Should().BeNull();

        await SeedMessagesAsync(familyId, 299);
        var res = await parent.PostIdempotentAsync($"{f}/assistant/messages", new { text = "301. mesaj" });
        res.StatusCode.Should().Be(HttpStatusCode.OK, "300 is only a note: no stop, no extra charge");
        (await res.Content.ReadFromJsonAsync<HeavyUseBody>())!.HeavyUseNotice.Should().Be(300);

        // The cap is not shown in the app.
        var json = await parent.GetStringAsync($"{f}/entitlements");
        json.Should().NotContain("1000").And.NotContain("assistantPerMonth").And.NotContain("assistantThisMonth");

        await SeedMessagesAsync(familyId, 1000 - 301);
        res = await parent.PostIdempotentAsync($"{f}/assistant/messages", new { text = "Bir tane daha" });
        res.StatusCode.Should().Be(HttpStatusCode.TooManyRequests, "Plus families are not sent to the paywall");
        var body = (await res.Content.ReadFromJsonAsync<FairUseBody>())!;
        body.Code.Should().Be("assistant.monthly_limit");
        body.ResetsAt.Should().BeAfter(api.Clock.GetUtcNow()).And.BeBefore(api.Clock.GetUtcNow().AddDays(32));
        (await res.Content.ReadAsStringAsync()).Should().NotContain("1000");
    }

    [Fact]
    public async Task Weekly_report_and_calendar_sync_need_plus()
    {
        var (parent, familyId, f, _, _) = await PairedAsync();
        await ShouldNeedPlus(await parent.GetAsync($"{f}/weekly-report"), "weekly_report");
        await ShouldNeedPlus(await parent.PostIdempotentAsync($"{f}/calendar-feed", null), "calendar_sync");
        await ShouldNeedPlus(await parent.PutAsJsonAsync($"{f}/external-events", new { events = Array.Empty<object>() }), "calendar_sync");

        await parent.MakePlusAsync(familyId);
        (await parent.GetAsync($"{f}/weekly-report")).StatusCode.Should().Be(HttpStatusCode.OK);
        (await parent.PostIdempotentAsync($"{f}/calendar-feed", null)).StatusCode.Should().Be(HttpStatusCode.Created);
    }

    [Fact]
    public async Task The_free_plan_blocks_five_apps_and_five_sites_and_lets_new_apps_open()
    {
        var (parent, familyId, f, childId, kid) = await PairedAsync();
        var apps = Enumerable.Range(1, 7).Select(i => new { package = $"com.game{i}", label = $"Oyun {i}", seconds = 0 }).ToArray();
        await kid.PostAsJsonAsync("/api/v1/child/apps", new { apps });
        for (var i = 1; i <= 5; i++)
        {
            (await parent.PutAsJsonAsync($"{f}/children/{childId}/apps/com.game{i}", new { rule = "Blocked" })).StatusCode.Should().Be(HttpStatusCode.OK);
        }

        await ShouldNeedPlus(await parent.PutAsJsonAsync($"{f}/children/{childId}/apps/com.game6", new { rule = "Blocked" }), "app_block_limit");
        (await parent.PutAsJsonAsync($"{f}/children/{childId}/apps/com.game6", new { rule = "Free" })).StatusCode.Should().Be(HttpStatusCode.OK,
            "only blocking counts");

        // A new install opens on the free plan (Plus keeps it closed until a parent decides).
        var rules = (await (await kid.PostAsJsonAsync("/api/v1/child/apps", new { apps = apps.Append(new { package = "com.new", label = "Yeni", seconds = 0 }).ToArray() }))
            .Content.ReadFromJsonAsync<AppRulesBody>())!;
        rules.Rules.Should().NotContain(r => r.Package == "com.new");

        for (var i = 1; i <= 5; i++)
        {
            (await parent.PostAsJsonAsync($"{f}/children/{childId}/web/sites", new { domain = $"site{i}.com", allowed = false })).StatusCode.Should().Be(HttpStatusCode.OK);
        }

        await ShouldNeedPlus(await parent.PostAsJsonAsync($"{f}/children/{childId}/web/sites", new { domain = "site6.com", allowed = false }), "site_block_limit");
        (await parent.PostAsJsonAsync($"{f}/children/{childId}/web/sites", new { domain = "okul.com", allowed = true })).StatusCode.Should().Be(HttpStatusCode.OK);
        await ShouldNeedPlus(await parent.PutAsJsonAsync($"{f}/children/{childId}/web", new { safe = true, allowListOnly = true }), "allow_list_only");

        await parent.MakePlusAsync(familyId);
        (await parent.PutAsJsonAsync($"{f}/children/{childId}/apps/com.game7", new { rule = "Blocked" })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await parent.PostAsJsonAsync($"{f}/children/{childId}/web/sites", new { domain = "site6.com", allowed = false })).StatusCode.Should().Be(HttpStatusCode.OK);
        rules = (await (await kid.PostAsJsonAsync("/api/v1/child/apps", new { apps = apps.Append(new { package = "com.newer", label = "Daha yeni", seconds = 0 }).ToArray() }))
            .Content.ReadFromJsonAsync<AppRulesBody>())!;
        rules.Rules.Should().Contain(r => r.Package == "com.newer" && r.Rule == "Blocked");
    }

    [Fact]
    public async Task The_vault_keeps_five_documents_on_the_free_plan()
    {
        var (parent, familyId, f, _, _) = await PairedAsync();
        for (var i = 0; i < 5; i++)
        {
            (await parent.PostAsJsonAsync($"{f}/vault", new { title = $"Belge {i}", category = "Other" })).IsSuccessStatusCode.Should().BeTrue();
        }

        await ShouldNeedPlus(await parent.PostAsJsonAsync($"{f}/vault", new { title = "Altıncı", category = "Other" }), "vault_limit");
        await parent.MakePlusAsync(familyId);
        (await parent.PostAsJsonAsync($"{f}/vault", new { title = "Altıncı", category = "Other" })).IsSuccessStatusCode.Should().BeTrue();
    }

    [Fact]
    public async Task The_lock_closes_five_days_a_week_on_the_free_plan_and_every_day_on_plus()
    {
        var (parent, familyId, f, childId, kid) = await PairedAsync();
        await parent.PutAsJsonAsync($"{f}/children/{childId}/screen-time/goal", new { dailyMinutes = 30 });
        string tz;
        using (var scope = api.Services.CreateScope())
        {
            tz = await scope.ServiceProvider.GetRequiredService<HallyDbContext>().Families.Where(x => x.Id == familyId).Select(x => x.TimeZoneId).FirstAsync();
        }

        // Go to this week's Sunday, so Monday to Friday can already be lock days.
        var today = FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), tz);
        var toSunday = (7 - (int)today.DayOfWeek) % 7;
        api.Clock.Advance(TimeSpan.FromDays(toSunday));
        try
        {
            var sunday = today.AddDays(toSunday);
            using (var scope = api.Services.CreateScope())
            {
                var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
                for (var d = 6; d >= 2; d--)
                {
                    var row = new ScreenUsage(familyId, childId, sunday.AddDays(-d), api.Clock.GetUtcNow());
                    row.Report(40 * 60, api.Clock.GetUtcNow());
                    row.MarkLocked(api.Clock.GetUtcNow());
                    db.ScreenUsages.Add(row);
                }

                await db.SaveChangesAsync();
            }

            var screen = (await (await kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = 31 * 60 })).Content.ReadFromJsonAsync<PausedScreenBody>())!;
            screen.Should().Be(new PausedScreenBody(false, true, 30), "five lock days are used this week: time is up but the tablet stays open");
            using (var scope = api.Services.CreateScope())
            {
                var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
                (await db.Notifications.AnyAsync(n => n.FamilyId == familyId && n.Kind == NotificationKind.ScreenTimeGoal && n.Title == "Ela: ekran süresi doldu"
                                                      && n.Body.Contains("ücretsiz kilit"))).Should().BeTrue();
            }

            await parent.MakePlusAsync(familyId);
            screen = (await (await kid.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = 32 * 60 })).Content.ReadFromJsonAsync<PausedScreenBody>())!;
            screen.Should().Be(new PausedScreenBody(true, false, 30));
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromDays(-toSunday));
        }
    }

    [Fact]
    public async Task The_parent_who_started_a_store_trial_hears_two_days_before_it_ends()
    {
        var (parent, familyId, _, _, _) = await PairedAsync();
        var token = $"sandbox-trial:hally_plus_yearly:{Guid.NewGuid():N}";
        (await parent.PostIdempotentAsync($"/api/v1/families/{familyId}/subscription/purchases",
            new { store = "GooglePlay", productId = "hally_plus_yearly", token })).EnsureSuccessStatusCode();

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var sub = await db.Subscriptions.SingleAsync(s => s.FamilyId == familyId);
        sub.InStoreTrial.Should().BeTrue();
        var job = scope.ServiceProvider.GetRequiredService<TrialEndingJob>();
        (await job.RunAsync(CancellationToken.None)).Should().Be(0, "a week is left");
        var jump = sub.ExpiresAt!.Value - api.Clock.GetUtcNow() - TimeSpan.FromDays(1);
        api.Clock.Advance(jump);
        try
        {
            (await job.RunAsync(CancellationToken.None)).Should().BeGreaterThanOrEqualTo(1);
            (await job.RunAsync(CancellationToken.None)).Should().Be(0, "once per trial");
            (await db.Notifications.SingleAsync(n => n.FamilyId == familyId && n.Kind == NotificationKind.TrialEnding)).Title
                .Should().Be("Hally Plus denemen 2 gün sonra bitiyor");
        }
        finally
        {
            api.Clock.Advance(-jump);
        }
    }
}
