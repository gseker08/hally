using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Domain.Common;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record ChangeBody(Guid Id, string Kind, string Status, Guid? ChildId, string? ChildName, Guid? TargetId, string Title, Guid RequestedByUserId,
    string RequestedByName);
public record SuggestMemberBody(Guid UserId, string DisplayName, string Role, bool CanPropose, bool CanProposeDelete);
public record SuggestFamilyBody(Guid Id, List<SuggestMemberBody> Members);
public record CreatorExamBody(Guid Id, string Subject, string? Outcome, int Cherries, Guid? CreatedByUserId);
public record CreatorTaskBody(Guid Id, string Title, List<Guid> ChildIds, Guid? CreatedByUserId);
public record CreatorHabitBody(Guid Id, Guid ChildId, string Title, Guid? CreatedByUserId);
public record CreatorHabitsBody(List<CreatorHabitBody> Habits);
public record CreatorChoreBody(Guid Id, string Title, int Points, Guid? ChildId, Guid? CreatedByUserId);
public record CreatorBoardBody(List<CreatorChoreBody> Chores);
public record LessonCell(Guid ChildId, int Weekday, int Period, string Subject);
public record LessonsBody(List<LessonCell> Lessons);

/// <summary>"Onay bekliyor": everything a caregiver enters waits for a parent (user's decision, 2026-12-06).</summary>
[Collection(ApiCollection.Name)]
public class CaregiverSuggestionTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Parent, HttpClient Nanny, string F, Guid FamilyId, Guid Ela, Guid Deniz, Guid NannyId, string Zone)> FamilyAsync()
    {
        var zone = TestZones.Daytime(api.Clock);
        var parent = await api.SignInAsync(Email(), "Güler");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = zone })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var ela = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var deniz = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Deniz" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver", childIds = new[] { ela.Id } }))
            .Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var nanny = await api.SignInAsync(Email(), "Ayşe");
        (await nanny.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        var me = (await parent.GetFromJsonAsync<SuggestFamilyBody>(f))!.Members.Single(m => m.DisplayName == "Ayşe");
        return (parent, nanny, f, family.Id, ela.Id, deniz.Id, me.UserId, zone);
    }

    private DateOnly Today(string zone) => FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), zone);

    private static async Task<ChangeBody> ProposeAsync(HttpClient client, string f, object body)
    {
        var res = await client.PostIdempotentAsync($"{f}/changes", body);
        res.StatusCode.Should().Be(HttpStatusCode.Created, await res.Content.ReadAsStringAsync());
        return (await res.Content.ReadFromJsonAsync<ChangeBody>())!;
    }

    [Fact]
    public async Task A_caregivers_exam_waits_for_a_parent_and_keeps_who_added_it()
    {
        var (parent, nanny, f, familyId, ela, _, nannyId, zone) = await FamilyAsync();
        var exam = new { childId = ela, subject = "Matematik", topics = "Kesirler", date = Today(zone).AddDays(5), slot = "2. ders", studyDaysBefore = 3 };

        // Straight to the exam list stays closed; the suggestion route is the way in.
        (await nanny.PostAsJsonAsync($"{f}/exams", exam)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        var change = await ProposeAsync(nanny, f, new { kind = "ExamCreate", exam });
        change.Status.Should().Be("Pending");
        change.ChildName.Should().Be("Ela");
        change.RequestedByName.Should().Be("Ayşe");

        (await parent.GetFromJsonAsync<List<CreatorExamBody>>($"{f}/exams"))!.Should().BeEmpty("nothing changes before a parent approves");
        (await nanny.GetFromJsonAsync<List<ChangeBody>>($"{f}/changes"))!.Should().ContainSingle(c => c.Id == change.Id);
        (await parent.GetFromJsonAsync<List<ChangeBody>>($"{f}/changes"))!.Should().ContainSingle(c => c.Id == change.Id && c.Title == "Matematik");

        var approved = await parent.PostAsJsonAsync($"{f}/changes/{change.Id}/approve", new { });
        approved.StatusCode.Should().Be(HttpStatusCode.OK, await approved.Content.ReadAsStringAsync());
        (await approved.Content.ReadFromJsonAsync<ChangeBody>())!.Status.Should().Be("Approved");

        var exams = (await parent.GetFromJsonAsync<List<CreatorExamBody>>($"{f}/exams"))!;
        exams.Should().ContainSingle(e => e.Subject == "Matematik" && e.CreatedByUserId == nannyId, "\"Ayşe ekledi\"");
        (await nanny.GetFromJsonAsync<List<ChangeBody>>($"{f}/changes"))!.Should().BeEmpty();

        // Both parents tapping: the second one is told it is decided.
        (await parent.PostAsJsonAsync($"{f}/changes/{change.Id}/approve", new { })).StatusCode.Should().Be(HttpStatusCode.Conflict);

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var notes = await db.Notifications.Where(n => n.FamilyId == familyId && (n.Kind == NotificationKind.ChangeProposed || n.Kind == NotificationKind.ChangeDecided)).ToListAsync();
        notes.Should().Contain(n => n.Kind == NotificationKind.ChangeProposed && n.Title == "Ayşe bir öneri gönderdi" && n.Body == "Yeni sınav: Matematik · Ela");
        notes.Should().Contain(n => n.Kind == NotificationKind.ChangeDecided && n.UserId == nannyId && n.Title == "Güler onayladı");
    }

    [Fact]
    public async Task Parents_choose_whether_a_caregiver_may_suggest_changes_and_deletes()
    {
        var (parent, nanny, f, _, ela, _, nannyId, zone) = await FamilyAsync();
        var member = (await parent.GetFromJsonAsync<SuggestFamilyBody>(f))!.Members.Single(m => m.UserId == nannyId);
        member.CanPropose.Should().BeTrue("on by default");
        member.CanProposeDelete.Should().BeFalse("off by default");

        var created = await parent.PostAsJsonAsync($"{f}/exams", new { childId = ela, subject = "Fen", date = Today(zone).AddDays(3) });
        var examId = (await created.Content.ReadFromJsonAsync<CreatorExamBody>())!.Id;
        var del = await nanny.PostIdempotentAsync($"{f}/changes", new { kind = "ExamDelete", targetId = examId });
        del.StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await del.Content.ReadAsStringAsync()).Should().Contain("change.delete_not_allowed");

        (await parent.PutAsJsonAsync($"{f}/members/{nannyId}/access", new { childIds = new[] { ela }, canSeeHealth = false, canProposeDelete = true }))
            .StatusCode.Should().Be(HttpStatusCode.OK);
        var change = await ProposeAsync(nanny, f, new { kind = "ExamDelete", targetId = examId });
        (await parent.PostAsync($"{f}/changes/{change.Id}/reject", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        (await parent.GetFromJsonAsync<List<CreatorExamBody>>($"{f}/exams"))!.Should().ContainSingle("rejected, so the exam stays");

        var again = await ProposeAsync(nanny, f, new { kind = "ExamDelete", targetId = examId });
        (await parent.PostAsync($"{f}/changes/{again.Id}/approve", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        (await parent.GetFromJsonAsync<List<CreatorExamBody>>($"{f}/exams"))!.Should().BeEmpty();

        // Turning suggestions off closes them; the other switches stay as they were.
        var off = await parent.PutAsJsonAsync($"{f}/members/{nannyId}/access", new { childIds = new[] { ela }, canSeeHealth = false, canPropose = false });
        (await off.Content.ReadFromJsonAsync<SuggestMemberBody>())!.Should().Match<SuggestMemberBody>(m => !m.CanPropose && m.CanProposeDelete);
        (await nanny.PostIdempotentAsync($"{f}/changes", new { kind = "HabitCreate", habit = new { childId = ela, title = "Kitap oku" } }))
            .StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Suggestions_stay_within_the_caregivers_children_and_parents_change_directly()
    {
        var (parent, nanny, f, _, ela, deniz, _, zone) = await FamilyAsync();
        (await nanny.PostIdempotentAsync($"{f}/changes", new { kind = "HabitCreate", habit = new { childId = deniz, title = "Kitap oku" } }))
            .StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await nanny.PostIdempotentAsync($"{f}/changes", new { kind = "ChoreCreate", chore = new { title = "Oyuncakları topla", points = 2 } }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "a caregiver with chosen children names the child");
        (await nanny.PostIdempotentAsync($"{f}/changes", new { kind = "ExamCreate" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await nanny.PostIdempotentAsync($"{f}/changes", new { kind = "Nope" })).StatusCode.Should().Be(HttpStatusCode.BadRequest);
        (await parent.PostIdempotentAsync($"{f}/changes", new { kind = "HabitCreate", habit = new { childId = ela, title = "Kitap oku" } }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        // The caregiver can take a suggestion back; another caregiver's or a parent's cannot be.
        var mine = await ProposeAsync(nanny, f, new { kind = "ExamCreate", exam = new { childId = ela, subject = "Türkçe", date = Today(zone).AddDays(2) } });
        (await parent.DeleteAsync($"{f}/changes/{mine.Id}")).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await nanny.DeleteAsync($"{f}/changes/{mine.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await parent.GetFromJsonAsync<List<ChangeBody>>($"{f}/changes"))!.Should().BeEmpty();
        (await nanny.PostAsync($"{f}/changes/{mine.Id}/approve", null)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task A_result_a_caregiver_enters_gives_cherries_only_from_the_parent()
    {
        var (parent, nanny, f, _, ela, _, _, zone) = await FamilyAsync();
        var examId = (await (await parent.PostAsJsonAsync($"{f}/exams", new { childId = ela, subject = "İngilizce", date = Today(zone) }))
            .Content.ReadFromJsonAsync<CreatorExamBody>())!.Id;
        var change = await ProposeAsync(nanny, f, new { kind = "ExamResult", targetId = examId, result = new { outcome = "Good", score = 85, cherries = 40 } });
        (await parent.PostAsJsonAsync($"{f}/changes/{change.Id}/approve", new { cherries = 3 })).StatusCode.Should().Be(HttpStatusCode.OK);
        var exam = (await parent.GetFromJsonAsync<List<CreatorExamBody>>($"{f}/exams"))!.Single();
        exam.Outcome.Should().Be("Good");
        exam.Cherries.Should().Be(3, "the caregiver's 40 is ignored, the parent gave 3");
    }

    [Fact]
    public async Task Tasks_chores_habits_and_timetable_cells_are_applied_on_approval()
    {
        var (parent, nanny, f, _, ela, _, nannyId, _) = await FamilyAsync();
        var task = await ProposeAsync(nanny, f, new { kind = "TaskCreate", task = new { title = "Kütüphane kitabını iade et", allDay = true, childIds = new[] { ela } } });
        var chore = await ProposeAsync(nanny, f, new { kind = "ChoreCreate", chore = new { title = "Oyuncakları topla", points = 2, childId = ela } });
        var habit = await ProposeAsync(nanny, f, new { kind = "HabitCreate", habit = new { childId = ela, title = "Dişlerini fırçala" } });
        var lesson = await ProposeAsync(nanny, f, new { kind = "LessonSet", lesson = new { childId = ela, weekday = 4, period = 2, subject = "Resim" } });
        (await parent.GetFromJsonAsync<List<ChangeBody>>($"{f}/changes"))!.Should().HaveCount(4);

        foreach (var c in new[] { task, habit, lesson })
        {
            (await parent.PostAsync($"{f}/changes/{c.Id}/approve", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        }

        (await parent.PostAsJsonAsync($"{f}/changes/{chore.Id}/approve", new { cherries = 5 })).StatusCode.Should().Be(HttpStatusCode.OK);

        (await parent.GetFromJsonAsync<List<CreatorTaskBody>>($"{f}/tasks"))!.Should()
            .ContainSingle(t => t.Title == "Kütüphane kitabını iade et" && t.CreatedByUserId == nannyId && t.ChildIds.SequenceEqual(new[] { ela }));
        (await parent.GetFromJsonAsync<CreatorBoardBody>($"{f}/points"))!.Chores.Should()
            .ContainSingle(c => c.Title == "Oyuncakları topla" && c.Points == 5 && c.CreatedByUserId == nannyId);
        var habits = (await parent.GetFromJsonAsync<CreatorHabitsBody>($"{f}/habits"))!.Habits;
        habits.Should().ContainSingle(h => h.Title == "Dişlerini fırçala" && h.CreatedByUserId == nannyId);
        (await parent.GetFromJsonAsync<LessonsBody>($"{f}/school"))!.Lessons.Should().ContainSingle(l => l.Weekday == 4 && l.Period == 2 && l.Subject == "Resim");

        // Clearing a cell or removing a habit counts as a delete.
        (await nanny.PostIdempotentAsync($"{f}/changes", new { kind = "LessonSet", lesson = new { childId = ela, weekday = 4, period = 2, subject = "" } }))
            .StatusCode.Should().Be(HttpStatusCode.Forbidden);
        await parent.PutAsJsonAsync($"{f}/members/{nannyId}/access", new { childIds = new[] { ela }, canSeeHealth = false, canProposeDelete = true });
        var clear = await ProposeAsync(nanny, f, new { kind = "LessonSet", lesson = new { childId = ela, weekday = 4, period = 2, subject = "" } });
        clear.Title.Should().Be("Resim");
        var drop = await ProposeAsync(nanny, f, new { kind = "HabitDelete", targetId = habits.Single().Id });
        (await parent.PostAsync($"{f}/changes/{clear.Id}/approve", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        (await parent.PostAsync($"{f}/changes/{drop.Id}/approve", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        (await parent.GetFromJsonAsync<LessonsBody>($"{f}/school"))!.Lessons.Should().BeEmpty();
        (await parent.GetFromJsonAsync<CreatorHabitsBody>($"{f}/habits"))!.Habits.Should().BeEmpty();
    }

    [Fact]
    public async Task A_suggestion_about_something_deleted_meanwhile_is_closed()
    {
        var (parent, nanny, f, _, ela, _, _, zone) = await FamilyAsync();
        var examId = (await (await parent.PostAsJsonAsync($"{f}/exams", new { childId = ela, subject = "Fen", date = Today(zone).AddDays(4) }))
            .Content.ReadFromJsonAsync<CreatorExamBody>())!.Id;
        var change = await ProposeAsync(nanny, f, new { kind = "ExamUpdate", targetId = examId, exam = new { childId = ela, subject = "Fen Bilimleri", date = Today(zone).AddDays(4) } });
        await parent.DeleteAsync($"{f}/exams/{examId}");
        var res = await parent.PostAsync($"{f}/changes/{change.Id}/approve", null);
        res.StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await res.Content.ReadAsStringAsync()).Should().Contain("change.target_gone");
        (await parent.GetFromJsonAsync<List<ChangeBody>>($"{f}/changes"))!.Should().BeEmpty();
    }
}
