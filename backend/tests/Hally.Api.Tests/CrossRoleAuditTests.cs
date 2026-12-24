using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Calls;
using Hally.Api.Features.Demo;
using Hally.Api.Features.Notifications;
using Hally.Api.Features.ScreenTime;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

/// <summary>Findings of the 2026-12-04 cross-role and security review: each test pins one closed gap.</summary>
[Collection(ApiCollection.Name)]
public class CrossRoleAuditTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Parent, Guid FamilyId, string F, ChildBody Ela, ChildBody Deniz, HttpClient Caregiver)> FamilyWithCaregiverOfElaAsync()
    {
        var parent = await api.SignInAsync(Email(), "Ayşe");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var ela = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        await parent.GiveHealthConsentAsync(f, ela.Id);
        var deniz = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Deniz" })).Content.ReadFromJsonAsync<ChildBody>())!;
        await parent.GiveHealthConsentAsync(f, deniz.Id);
        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver", childIds = new[] { ela.Id } }))
            .Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var caregiver = await api.SignInAsync(Email(), "Zeynep");
        (await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        return (parent, family.Id, f, ela, deniz, caregiver);
    }

    private async Task<T> Run<T>(Func<IServiceProvider, Task<T>> action)
    {
        using var scope = api.Services.CreateScope();
        return await action(scope.ServiceProvider);
    }

    private async Task WithClockAdvanced(TimeSpan by, Func<Task> action)
    {
        api.Clock.Advance(by);
        try
        {
            await action();
        }
        finally
        {
            api.Clock.Advance(-by);
        }
    }

    [Fact]
    public async Task A_caregiver_is_not_told_when_a_child_outside_their_list_reaches_the_screen_time_goal()
    {
        var (parent, _, f, _, deniz, caregiver) = await FamilyWithCaregiverOfElaAsync();
        (await parent.PutAsJsonAsync($"{f}/children/{deniz.Id}/screen-time/goal", new { dailyMinutes = 30 })).StatusCode.Should().Be(HttpStatusCode.OK);
        await parent.PostAsync($"{f}/children/{deniz.Id}/screen-time/start", null);
        await WithClockAdvanced(TimeSpan.FromMinutes(31), async () =>
            (await Run(sp => sp.GetRequiredService<ScreenTimeGoalJob>().RunAsync(default))).Should().Be(1));
        await parent.PostAsync($"{f}/children/{deniz.Id}/screen-time/stop", null);

        (await parent.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().Contain(n => n.Kind == "ScreenTimeGoal");
        (await caregiver.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().NotContain(n => n.Kind == "ScreenTimeGoal");
    }

    [Fact]
    public async Task A_reminder_for_everyone_skips_a_caregiver_who_does_not_look_after_the_child()
    {
        var (parent, _, f, ela, deniz, caregiver) = await FamilyWithCaregiverOfElaAsync();
        var due = api.Clock.GetUtcNow().AddHours(3);
        var denizTask = (await (await parent.PostIdempotentAsync($"{f}/tasks", new { title = "Deniz aşı randevusu", dueAt = due, childIds = new[] { deniz.Id } }))
            .Content.ReadFromJsonAsync<TaskBody>())!;
        var elaTask = (await (await parent.PostIdempotentAsync($"{f}/tasks", new { title = "Ela yüzme", dueAt = due, childIds = new[] { ela.Id } }))
            .Content.ReadFromJsonAsync<TaskBody>())!;
        foreach (var task in new[] { denizTask, elaTask })
        {
            (await parent.PostIdempotentAsync($"{f}/reminders",
                new { target = "Task", targetId = task.Id, fireAt = api.Clock.GetUtcNow().AddHours(2), forEveryone = true })).StatusCode.Should().Be(HttpStatusCode.Created);
        }

        await WithClockAdvanced(TimeSpan.FromHours(2).Add(TimeSpan.FromMinutes(1)), async () =>
            await Run(sp => sp.GetRequiredService<ReminderDispatcher>().RunAsync(default)));

        var mine = (await caregiver.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items;
        mine.Should().Contain(n => n.TargetId == elaTask.Id);
        mine.Should().NotContain(n => n.TargetId == denizTask.Id);
        (await parent.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().Contain(n => n.TargetId == denizTask.Id);
    }

    [Fact]
    public async Task A_caregiver_lists_only_reminders_for_what_they_may_see()
    {
        var (parent, _, f, ela, deniz, caregiver) = await FamilyWithCaregiverOfElaAsync();
        var due = api.Clock.GetUtcNow().AddHours(3);
        async Task<Guid> Task(object body) => (await (await parent.PostIdempotentAsync($"{f}/tasks", body)).Content.ReadFromJsonAsync<TaskBody>())!.Id;
        var own = await Task(new { title = "Doktor randevum", dueAt = due });
        var denizTask = await Task(new { title = "Deniz aşı", dueAt = due, childIds = new[] { deniz.Id } });
        var elaTask = await Task(new { title = "Ela yüzme", dueAt = due, childIds = new[] { ela.Id } });
        foreach (var (id, everyone) in new[] { (own, false), (denizTask, true), (elaTask, true) })
        {
            (await parent.PostIdempotentAsync($"{f}/reminders",
                new { target = "Task", targetId = id, fireAt = api.Clock.GetUtcNow().AddHours(2), forEveryone = everyone })).StatusCode.Should().Be(HttpStatusCode.Created);
        }

        var seen = await caregiver.GetStringAsync($"{f}/reminders");
        seen.Should().Contain(elaTask.ToString()).And.NotContain(own.ToString()).And.NotContain(denizTask.ToString());
        var all = await parent.GetStringAsync($"{f}/reminders");
        all.Should().Contain(own.ToString()).And.Contain(denizTask.ToString()).And.Contain(elaTask.ToString());
    }

    [Fact]
    public async Task Medication_reminders_go_only_to_adults_who_look_after_that_child()
    {
        var (parent, _, f, _, deniz, caregiver) = await FamilyWithCaregiverOfElaAsync();
        var res = await parent.PostIdempotentAsync($"{f}/medications",
            new { childId = deniz.Id, name = "Ateş şurubu", dose = "5 ml", minIntervalMinutes = 240, maxDosesPerDay = 4, remindNextDose = true });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var med = (await res.Content.ReadFromJsonAsync<MedicationIdBody>())!;
        (await parent.PostIdempotentAsync($"{f}/medications/{med.Id}/doses", new { })).StatusCode.Should().Be(HttpStatusCode.Created);

        await WithClockAdvanced(TimeSpan.FromHours(4).Add(TimeSpan.FromMinutes(1)), async () =>
            await Run(sp => sp.GetRequiredService<Hally.Api.Features.Medications.MedicationDueJob>().RunAsync(default)));

        (await parent.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().Contain(n => n.Kind == "MedicationDue");
        (await caregiver.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().NotContain(n => n.Kind == "MedicationDue");
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task A_relative_sees_and_hears_about_medicines_only_with_the_health_permission(bool canSeeHealth)
    {
        var (parent, _, f, ela, _, caregiver) = await FamilyWithCaregiverOfElaAsync();
        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", new { role = "relative", kinship = "PaternalGrandmother", canSeeHealth }))
            .Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var relative = await api.SignInAsync(Email(), "Babaanne");
        (await relative.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        var med = (await (await parent.PostIdempotentAsync($"{f}/medications",
            new { childId = ela.Id, name = "Ateş şurubu", dose = "5 ml", minIntervalMinutes = 240, maxDosesPerDay = 4, remindNextDose = true }))
            .Content.ReadFromJsonAsync<MedicationIdBody>())!;
        (await parent.PostIdempotentAsync($"{f}/medications/{med.Id}/doses", new { })).StatusCode.Should().Be(HttpStatusCode.Created);

        var list = await relative.GetFromJsonAsync<List<MedicationIdBody>>($"{f}/medications");
        list!.Any(m => m.Id == med.Id).Should().Be(canSeeHealth);
        (await relative.GetAsync($"{f}/medications/{med.Id}/doses")).StatusCode.Should().Be(canSeeHealth ? HttpStatusCode.OK : HttpStatusCode.NotFound);
        // The caregiver who looks after Ela gives her medicines, with or without the health card.
        (await caregiver.GetFromJsonAsync<List<MedicationIdBody>>($"{f}/medications"))!.Should().Contain(m => m.Id == med.Id);

        await WithClockAdvanced(TimeSpan.FromHours(4).Add(TimeSpan.FromMinutes(1)), async () =>
            await Run(sp => sp.GetRequiredService<Hally.Api.Features.Medications.MedicationDueJob>().RunAsync(default)));
        (await relative.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Any(n => n.Kind == "MedicationDue").Should().Be(canSeeHealth);
        (await caregiver.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().Contain(n => n.Kind == "MedicationDue");
    }

    [Theory]
    [InlineData("rides")]
    [InlineData("rides?from=0001-01-01")]
    [InlineData("rides?from=9999-12-31&to=9999-12-31")]
    [InlineData("screen-time/week?start=0001-01-01")]
    [InlineData("duties?start=9999-12-31")]
    [InlineData("balance?from=0001-01-01&to=0001-01-02")]
    public async Task An_absurd_or_missing_date_is_a_400_not_a_server_error(string path)
    {
        var (parent, _, f, _, _, _) = await FamilyWithCaregiverOfElaAsync();
        var res = await parent.GetAsync($"{f}/{path}");
        res.StatusCode.Should().Be(HttpStatusCode.BadRequest);
        (await res.Content.ReadAsStringAsync()).Should().Contain("request.date_invalid");
    }

    [Fact]
    public async Task A_huge_task_page_number_is_an_empty_page_not_a_server_error()
    {
        var (parent, _, f, _, _, _) = await FamilyWithCaregiverOfElaAsync();
        (await parent.GetAsync($"{f}/tasks?page=999999999&pageSize=999999999")).StatusCode.Should().Be(HttpStatusCode.OK);
    }

    [Fact]
    public void A_call_room_token_is_good_for_joining_only_a_few_minutes()
    {
        LiveKitTokens.TokenLifetime.Should().BeLessThanOrEqualTo(TimeSpan.FromMinutes(10));
        using var scope = api.Services.CreateScope();
        var token = scope.ServiceProvider.GetRequiredService<LiveKitTokens>().Create("user:x", "X", "hally-room");
        var jwt = new JwtSecurityTokenHandler().ReadJwtToken(token);
        (jwt.ValidTo - jwt.IssuedAt).Should().BeLessThanOrEqualTo(TimeSpan.FromMinutes(10));
    }

    [Fact]
    public void The_demo_scan_has_a_server_wide_cap()
    {
        var guard = new DemoGuard(2);
        guard.TryScan().Should().BeTrue();
        guard.TryScan().Should().BeTrue();
        guard.TryScan().Should().BeFalse();
    }

    [Fact]
    public async Task The_api_description_builds()
    {
        (await api.CreateClient().GetAsync("/swagger/v1/swagger.json")).StatusCode.Should().Be(HttpStatusCode.OK);
    }

    [Fact]
    public async Task Another_familys_child_through_ones_own_family_is_not_found()
    {
        // Go-live check of 2026-12-24: these lists answered an empty 200 instead of 404 (nothing leaked, but they hid the mistake).
        var (_, _, _, ela, _, _) = await FamilyWithCaregiverOfElaAsync();
        var stranger = await api.SignInAsync(Email(), "Yabancı");
        var own = (await (await stranger.PostIdempotentAsync("/api/v1/families", new { name = "Kaya" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        foreach (var path in new[] { "apps", "caregiver-notes" })
        {
            (await stranger.GetAsync($"/api/v1/families/{own.Id}/children/{ela.Id}/{path}")).StatusCode.Should().Be(HttpStatusCode.NotFound, path);
        }
    }

    [Fact]
    public async Task A_person_creates_one_family_but_can_still_join_another()
    {
        var anne = await api.SignInAsync(Email(), "Ayşe");
        (await anne.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz" })).StatusCode.Should().Be(HttpStatusCode.Created);
        var second = await anne.PostIdempotentAsync("/api/v1/families", new { name = "İkinci" });
        second.StatusCode.Should().Be(HttpStatusCode.Conflict);
        (await second.Content.ReadAsStringAsync()).Should().Contain("family.limit_reached");

        var other = await api.SignInAsync(Email(), "Zeynep");
        var otherFamily = (await (await other.PostIdempotentAsync("/api/v1/families", new { name = "Kaya" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await other.PostIdempotentAsync($"/api/v1/families/{otherFamily.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        (await anne.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK, "joining by invitation stays open");
    }

    [Fact]
    public async Task A_deleted_accounts_token_stops_working_at_once()
    {
        var anne = await api.SignInAsync(Email(), "Ayşe");
        var family = (await (await anne.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        (await anne.GetAsync("/api/v1/me")).StatusCode.Should().Be(HttpStatusCode.OK, "the account is now cached as live");
        (await anne.DeleteAsync("/api/v1/me?confirm=true")).StatusCode.Should().Be(HttpStatusCode.NoContent);

        (await anne.GetAsync("/api/v1/me")).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
        (await anne.PostIdempotentAsync("/api/v1/families", new { name = "Yeni" })).StatusCode.Should().Be(HttpStatusCode.Unauthorized, "not a 500 from a missing user");
        (await anne.PostIdempotentAsync($"/api/v1/families/{family.Id}/tasks", new { title = "X", allDay = false })).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
    }
}

public record MedicationIdBody(Guid Id);
