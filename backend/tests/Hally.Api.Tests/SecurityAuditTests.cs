using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.ChildMode;
using Hally.Domain.Activities;

namespace Hally.Api.Tests;

public record WeeklySummaryAuditBody(int TasksCompleted, List<ChildCountBody> Children);

/// <summary>Findings of the 2026-11-30 roles and cherries review: each test pins one closed gap.</summary>
[Collection(ApiCollection.Name)]
public class SecurityAuditTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Parent, string F, ChildBody Ela, ChildBody Deniz)> FamilyAsync()
    {
        var parent = await api.SignInAsync(Email(), "Ayşe");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = TestZones.Daytime(api.Clock) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var ela = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Ela", birthYear = api.Clock.GetUtcNow().Year - 8 }))
            .Content.ReadFromJsonAsync<ChildBody>())!;
        var deniz = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Deniz" })).Content.ReadFromJsonAsync<ChildBody>())!;
        return (parent, f, ela, deniz);
    }

    private async Task<HttpClient> CaregiverForAsync(HttpClient parent, string f, params Guid[] childIds)
    {
        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver", childIds }))
            .Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var caregiver = await api.SignInAsync(Email(), "Zeynep");
        (await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        return caregiver;
    }

    private async Task<HttpClient> PairAsync(HttpClient parent, string f, Guid childId)
    {
        var code = (await (await parent.PostAsync($"{f}/children/{childId}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code })).Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        return kid;
    }

    [Fact]
    public async Task A_caregiver_whose_invited_children_were_all_removed_sees_no_child_not_every_child()
    {
        var (parent, f, ela, deniz) = await FamilyAsync();
        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver", childIds = new[] { ela.Id } }))
            .Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        (await parent.DeleteAsync($"{f}/children/{ela.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);

        var caregiver = await api.SignInAsync(Email(), "Zeynep");
        (await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);

        (await caregiver.GetFromJsonAsync<ScopedFamilyBody>(f))!.Children.Should().BeEmpty();
        (await caregiver.PostIdempotentAsync($"{f}/children/{deniz.Id}/screen-time/start", null)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task A_caregiver_cannot_tick_or_untick_the_habit_of_a_child_outside_their_list()
    {
        var (parent, f, ela, deniz) = await FamilyAsync();
        var caregiver = await CaregiverForAsync(parent, f, ela.Id);
        await parent.PostAsJsonAsync($"{f}/habits", new { childId = ela.Id, title = "Diş fırçala" });
        await parent.PostAsJsonAsync($"{f}/habits", new { childId = deniz.Id, title = "Kitap oku" });
        var habits = (await parent.GetFromJsonAsync<HabitsBody>($"{f}/habits"))!.Habits;
        var mine = habits.Single(h => h.ChildId == ela.Id);
        var other = habits.Single(h => h.ChildId == deniz.Id);

        (await caregiver.PostAsJsonAsync($"{f}/habits/{mine.Id}/check", new { })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await caregiver.PostAsJsonAsync($"{f}/habits/{other.Id}/check", new { })).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await caregiver.DeleteAsync($"{f}/habits/{other.Id}/check")).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await parent.GetFromJsonAsync<HabitsBody>($"{f}/habits"))!.Habits.Single(h => h.Id == other.Id).DoneToday.Should().BeFalse();
    }

    [Fact]
    public async Task A_caregiver_reminds_only_about_their_children_and_cancels_only_their_own_reminders()
    {
        var (parent, f, ela, deniz) = await FamilyAsync();
        var caregiver = await CaregiverForAsync(parent, f, ela.Id);
        var elaTask = (await (await parent.PostIdempotentAsync($"{f}/tasks", new { title = "Ela yüzme", childIds = new[] { ela.Id } }))
            .Content.ReadFromJsonAsync<TaskBody>())!;
        var denizTask = (await (await parent.PostIdempotentAsync($"{f}/tasks", new { title = "Deniz aşı", childIds = new[] { deniz.Id } }))
            .Content.ReadFromJsonAsync<TaskBody>())!;
        var at = api.Clock.GetUtcNow().AddHours(3);

        (await caregiver.PostIdempotentAsync($"{f}/reminders", new { target = "Task", targetId = denizTask.Id, fireAt = at, forEveryone = false }))
            .StatusCode.Should().Be(HttpStatusCode.NotFound);
        var own = await caregiver.PostIdempotentAsync($"{f}/reminders", new { target = "Task", targetId = elaTask.Id, fireAt = at, forEveryone = false });
        own.StatusCode.Should().Be(HttpStatusCode.Created);
        var ownId = (await own.Content.ReadFromJsonAsync<ReminderBody>())!.Id;

        var parents = (await (await parent.PostIdempotentAsync($"{f}/reminders", new { target = "Task", targetId = denizTask.Id, fireAt = at, forEveryone = false }))
            .Content.ReadFromJsonAsync<ReminderBody>())!;
        (await caregiver.DeleteAsync($"{f}/reminders/{parents.Id}")).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await caregiver.DeleteAsync($"{f}/reminders/{ownId}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await parent.DeleteAsync($"{f}/reminders/{parents.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
    }

    [Fact]
    public async Task The_weekly_card_of_a_caregiver_names_only_their_children()
    {
        var (parent, f, ela, deniz) = await FamilyAsync();
        var caregiver = await CaregiverForAsync(parent, f, ela.Id);
        foreach (var (title, child) in new[] { ("Ela yüzme", ela.Id), ("Deniz aşı", deniz.Id) })
        {
            var task = (await (await parent.PostIdempotentAsync($"{f}/tasks", new { title, childIds = new[] { child } })).Content.ReadFromJsonAsync<TaskBody>())!;
            await parent.PostIdempotentAsync($"{f}/tasks/{task.Id}/complete", null);
        }

        var mine = (await caregiver.GetFromJsonAsync<WeeklySummaryAuditBody>($"{f}/weekly-summary?includeChildNames=true"))!;
        mine.Children.Select(c => c.FirstName).Should().Equal("Ela");
        mine.TasksCompleted.Should().Be(1);
        (await parent.GetFromJsonAsync<WeeklySummaryAuditBody>($"{f}/weekly-summary?includeChildNames=true"))!.Children.Should().HaveCount(2);
    }

    [Fact]
    public async Task Two_approvals_of_one_claim_at_the_same_moment_give_the_cherries_once()
    {
        var (parent, f, ela, _) = await FamilyAsync();
        var kid = await PairAsync(parent, f, ela.Id);
        var bike = ActivityCatalog.IdOf("bike");
        (await kid.PostAsync($"/api/v1/child/activities/{bike}/done", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        var claim = (await parent.GetFromJsonAsync<List<ClaimBody>>($"{f}/claims"))!.Single();

        // A double tap, or both parents at once.
        var answers = await Task.WhenAll(Enumerable.Range(0, 4).Select(_ => parent.PostAsync($"{f}/claims/{claim.Id}/approve", null)));
        answers.Count(a => a.StatusCode == HttpStatusCode.OK).Should().Be(1);
        answers.Where(a => a.StatusCode != HttpStatusCode.OK).Should().OnlyContain(a => a.StatusCode == HttpStatusCode.UnprocessableEntity);

        (await kid.GetFromJsonAsync<ChildHomeBody>("/api/v1/child/home"))!.Balance.Should().Be(claim.Cherries);
    }

    [Fact]
    public async Task Saving_an_exam_result_twice_at_once_gives_its_cherries_once()
    {
        var (parent, f, ela, _) = await FamilyAsync();
        var kid = await PairAsync(parent, f, ela.Id);
        var today = (await kid.GetFromJsonAsync<ChildHomeBody>("/api/v1/child/home"))!.Screen.Day;
        var exam = (await (await parent.PostAsJsonAsync($"{f}/exams", new { childId = ela.Id, subject = "Türkçe", date = today, studyDaysBefore = 3 }))
            .Content.ReadFromJsonAsync<ExamBody>())!;

        var answers = await Task.WhenAll(Enumerable.Range(0, 4)
            .Select(_ => parent.PutAsJsonAsync($"{f}/exams/{exam.Id}/result", new { outcome = "Great", score = 92, cherries = 5 })));
        answers.Should().OnlyContain(a => a.StatusCode == HttpStatusCode.OK);

        (await kid.GetFromJsonAsync<ChildHomeBody>("/api/v1/child/home"))!.Balance.Should().Be(5);
    }

    [Fact]
    public async Task Changing_the_exit_PIN_needs_the_current_one_unless_the_parent_resets_it()
    {
        var (parent, f, _, _) = await FamilyAsync();
        (await parent.PutAsJsonAsync($"{f}/child-mode/exit-pin", new { pin = "2580" })).StatusCode.Should().Be(HttpStatusCode.OK, "the first PIN needs nothing");

        var res = await parent.PutAsJsonAsync($"{f}/child-mode/exit-pin", new { pin = "1111" });
        res.StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await res.Content.ReadAsStringAsync()).Should().Contain("child.exit_pin_current_wrong");
        (await parent.PutAsJsonAsync($"{f}/child-mode/exit-pin", new { pin = "1111", currentPin = "0000" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await parent.PutAsJsonAsync($"{f}/child-mode/exit-pin", new { pin = (string?)null })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "removing needs it too");

        (await parent.PutAsJsonAsync($"{f}/child-mode/exit-pin", new { pin = "1111", currentPin = "2580" })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await parent.PutAsJsonAsync($"{f}/child-mode/exit-pin", new { pin = "4321", reset = true })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await parent.PutAsJsonAsync($"{f}/child-mode/exit-pin", new { pin = "9999", currentPin = "1111" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
    }

    [Fact]
    public void Wrong_pairing_codes_from_everywhere_stop_pairing_for_a_while()
    {
        var guard = new PairGuard(3);
        guard.Blocked.Should().BeFalse();
        guard.Failed();
        guard.Failed();
        guard.Blocked.Should().BeFalse();
        guard.Failed();
        guard.Blocked.Should().BeTrue();
    }

    [Fact]
    public void An_IPv6_network_counts_as_one_address_for_pairing()
    {
        PairGuard.ClientKey(IPAddress.Parse("2a01:4f8:1:2:aaaa::1")).Should().Be(PairGuard.ClientKey(IPAddress.Parse("2a01:4f8:1:2:bbbb::9")));
        PairGuard.ClientKey(IPAddress.Parse("2a01:4f8:1:3::1")).Should().NotBe(PairGuard.ClientKey(IPAddress.Parse("2a01:4f8:1:2::1")));
        PairGuard.ClientKey(IPAddress.Parse("::ffff:10.0.0.7")).Should().Be("10.0.0.7");
        PairGuard.ClientKey(null).Should().Be("unknown");
    }
}
