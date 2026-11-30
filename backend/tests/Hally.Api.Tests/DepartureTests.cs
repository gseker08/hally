using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Privacy;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record HandoverPersonBody(Guid UserId, string Name, string Role, string? Kinship);
public record HandoverTaskBody(Guid Id, string Title, Guid? ToUserId);
public record HandoverRuleBody(Guid Id, int Weekday, string Kind, Guid? ToUserId);
public record HandoverBody(DateOnly Today, DateOnly? LastDay, bool AskHandoff, bool AskNote, List<HandoverTaskBody> Tasks, List<HandoverRuleBody> Rules,
    List<HandoverPersonBody> People);
public record DepartingMemberBody(Guid UserId, string DisplayName, string Role, DateTimeOffset? AccessUntil, bool Departing, bool AskNote);
public record DepartingFamilyBody(Guid Id, List<DepartingMemberBody> Members);
public record FormerBody(Guid Id, Guid UserId, string DisplayName, List<Guid> ChildIds, bool CanSeeHealth);
public record NoteBody(Guid Id, string? ByName, string? Routines, string? Watch, string? Tips, bool Mine);
public record DutyRuleBody(int Weekday, string Kind, Guid? AssigneeUserId, string? AssigneeName);
public record DutyRulesBody(List<DutyRuleBody> Rules);

[Collection(ApiCollection.Name)]
public class DepartureTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Client, Guid Id)> JoinAsync(HttpClient parent, Guid familyId, string name, object body)
    {
        var invite = (await (await parent.PostIdempotentAsync($"/api/v1/families/{familyId}/invitations", body)).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var client = await api.SignInAsync(Email(), name);
        (await client.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();
        return (client, (await client.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id);
    }

    [Fact]
    public async Task Planned_departure_hands_over_tasks_and_school_runs_and_tells_the_other_parent()
    {
        var ayse = await api.SignInAsync(Email(), "Güler");
        var family = (await (await ayse.PostIdempotentAsync("/api/v1/families", new { name = "Şeker" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var ayseId = (await ayse.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        var (mehmet, mehmetId) = await JoinAsync(ayse, family.Id, "Mehmet", new { });
        var (nanny, nannyId) = await JoinAsync(ayse, family.Id, "Ayşe Bakıcı", new { role = "caregiver" });
        var (_, grandmaId) = await JoinAsync(ayse, family.Id, "Fatma", new { role = "relative", kinship = "PaternalGrandmother" });
        var ela = (await (await ayse.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;

        var card = (await (await ayse.PostIdempotentAsync($"{f}/tasks", new { title = "Aşı kartını getir", assigneeUserId = nannyId })).Content.ReadFromJsonAsync<TaskBody>())!;
        var bag = (await (await ayse.PostIdempotentAsync($"{f}/tasks", new { title = "Spor çantası", assigneeUserId = nannyId })).Content.ReadFromJsonAsync<TaskBody>())!;
        (await ayse.PutAsJsonAsync($"{f}/duties/rules/0/PickUp", new { assigneeUserId = nannyId, time = "15:30:00" })).EnsureSuccessStatusCode();
        (await ayse.PutAsJsonAsync($"{f}/duties/rules/2/PickUp", new { assigneeUserId = nannyId, time = "15:30:00" })).EnsureSuccessStatusCode();

        // The handover list shows her tasks and school runs, and everyone who can take them, the relative included.
        var list = (await ayse.GetFromJsonAsync<HandoverBody>($"{f}/members/{nannyId}/handover"))!;
        list.Tasks.Select(t => t.Title).Should().BeEquivalentTo("Aşı kartını getir", "Spor çantası");
        list.Rules.Should().HaveCount(2);
        list.People.Select(p => p.UserId).Should().BeEquivalentTo([ayseId, mehmetId, grandmaId]);
        list.People.Single(p => p.UserId == grandmaId).Kinship.Should().Be("PaternalGrandmother");
        (await nanny.GetAsync($"{f}/members/{nannyId}/handover")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await ayse.GetAsync($"{f}/members/{mehmetId}/handover")).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        var lastDay = list.Today.AddDays(3);
        var rules = list.Rules.OrderBy(r => r.Weekday).ToList();
        var plan = await ayse.PutAsJsonAsync($"{f}/members/{nannyId}/departure", new
        {
            lastDay,
            askHandoff = true,
            askNote = true,
            items = new object[]
            {
                new { kind = "Task", id = card.Id, toUserId = ayseId },
                new { kind = "Task", id = bag.Id, toUserId = mehmetId },
                new { kind = "DutyRule", id = rules[0].Id, toUserId = grandmaId },
                new { kind = "DutyRule", id = rules[1].Id, toUserId = (Guid?)null },
            },
        });
        plan.StatusCode.Should().Be(HttpStatusCode.OK);
        (await plan.Content.ReadFromJsonAsync<HandoverBody>())!.LastDay.Should().Be(lastDay);
        (await ayse.PutAsJsonAsync($"{f}/members/{nannyId}/departure", new { lastDay = list.Today.AddDays(-1) })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await ayse.PutAsJsonAsync($"{f}/members/{nannyId}/departure", new { lastDay, items = new[] { new { kind = "Task", id = Guid.NewGuid(), toUserId = ayseId } } }))
            .StatusCode.Should().Be(HttpStatusCode.NotFound);

        // She sees her own departure (for the last-day card); nothing has moved yet.
        var seen = (await nanny.GetFromJsonAsync<DepartingFamilyBody>(f))!.Members.Single(m => m.UserId == nannyId);
        seen.Departing.Should().BeTrue();
        seen.AskNote.Should().BeTrue();
        seen.AccessUntil.Should().NotBeNull();
        (await ayse.GetFromJsonAsync<List<TaskBody>>($"{f}/tasks"))!.Should().OnlyContain(t => t.AssigneeUserId == nannyId);

        // She leaves a note for the next caregiver; parents read it.
        (await nanny.PutAsJsonAsync($"{f}/children/{ela.Id}/caregiver-notes/mine", new { routines = "Uykudan önce kitap.", watch = "", tips = "Şarkı sakinleştirir." }))
            .StatusCode.Should().Be(HttpStatusCode.OK);
        (await nanny.PutAsJsonAsync($"{f}/children/{ela.Id}/caregiver-notes/mine", new { routines = " " })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        // The last day passes: the hourly job removes her and applies the handover.
        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            var past = api.Clock.GetUtcNow().AddMinutes(-1);
            await db.FamilyMembers.Where(m => m.FamilyId == family.Id && m.UserId == nannyId).ExecuteUpdateAsync(u => u.SetProperty(m => m.AccessUntil, past));
            (await scope.ServiceProvider.GetRequiredService<CaregiverExpiryJob>().RunAsync(CancellationToken.None)).Should().BeGreaterThan(0);
        }

        var tasks = (await ayse.GetFromJsonAsync<List<TaskBody>>($"{f}/tasks"))!;
        tasks.Single(t => t.Id == card.Id).AssigneeUserId.Should().Be(ayseId);
        tasks.Single(t => t.Id == bag.Id).AssigneeUserId.Should().Be(mehmetId);
        var week = (await ayse.GetFromJsonAsync<DutyRulesBody>($"{f}/duties"))!;
        week.Rules.Single(r => r.Weekday == 0).AssigneeUserId.Should().Be(grandmaId);
        week.Rules.Single(r => r.Weekday == 2).AssigneeUserId.Should().BeNull("left empty: no one shows as a gone caregiver");

        var notes = (await ayse.GetFromJsonAsync<List<NoteBody>>($"{f}/children/{ela.Id}/caregiver-notes"))!;
        notes.Should().ContainSingle(n => n.ByName == "Ayşe Bakıcı" && n.Routines == "Uykudan önce kitap." && n.Watch == null && !n.Mine);

        var former = (await ayse.GetFromJsonAsync<List<FormerBody>>($"{f}/former-caregivers"))!;
        former.Should().ContainSingle(x => x.UserId == nannyId && x.DisplayName == "Ayşe Bakıcı");
        (await mehmet.GetAsync($"{f}/former-caregivers")).StatusCode.Should().Be(HttpStatusCode.OK);

        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            var left = await db.Notifications.Where(n => n.FamilyId == family.Id && n.Kind == NotificationKind.CaregiverLeft).ToListAsync();
            left.Select(n => n.UserId).Should().BeEquivalentTo([ayseId, mehmetId]);
            left[0].Title.Should().Contain("Ayşe");
            left[0].Body.Should().Contain("3 iş devredildi").And.Contain("1 okul nöbeti boş kaldı");
        }

        // Invited back, she leaves "Eski bakıcılar".
        var again = (await (await ayse.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver", childIds = former[0].ChildIds })).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        (await nanny.PostIdempotentAsync($"/api/v1/invitations/{again.Token}/accept", null)).EnsureSuccessStatusCode();
        (await ayse.GetFromJsonAsync<List<FormerBody>>($"{f}/former-caregivers"))!.Should().BeEmpty();
    }

    [Fact]
    public async Task Cancelling_a_departure_keeps_access_and_removing_a_caregiver_now_tells_only_the_other_parent()
    {
        var ayse = await api.SignInAsync(Email(), "Ayşe");
        var family = (await (await ayse.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var ayseId = (await ayse.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        var (_, mehmetId) = await JoinAsync(ayse, family.Id, "Mehmet", new { });
        var (nanny, nannyId) = await JoinAsync(ayse, family.Id, "Zeynep", new { role = "caregiver" });
        var list = (await ayse.GetFromJsonAsync<HandoverBody>($"{f}/members/{nannyId}/handover"))!;

        (await ayse.PutAsJsonAsync($"{f}/members/{nannyId}/departure", new { lastDay = list.Today })).EnsureSuccessStatusCode();
        (await ayse.DeleteAsync($"{f}/members/{nannyId}/departure")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        var me = (await nanny.GetFromJsonAsync<DepartingFamilyBody>(f))!.Members.Single(m => m.UserId == nannyId);
        me.Departing.Should().BeFalse();
        me.AccessUntil.Should().BeNull();

        (await ayse.PutAsJsonAsync($"{f}/duties/rules/1/DropOff", new { assigneeUserId = nannyId })).EnsureSuccessStatusCode();
        (await ayse.DeleteAsync($"{f}/members/{nannyId}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await ayse.GetFromJsonAsync<DutyRulesBody>($"{f}/duties"))!.Rules.Single(r => r.Weekday == 1).AssigneeUserId.Should().BeNull();

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var left = await db.Notifications.Where(n => n.FamilyId == family.Id && n.Kind == NotificationKind.CaregiverLeft).ToListAsync();
        left.Select(n => n.UserId).Should().Equal(mehmetId);
        left.Should().NotContain(n => n.UserId == ayseId);
    }
}
