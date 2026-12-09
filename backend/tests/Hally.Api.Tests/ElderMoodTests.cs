using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Summary;
using Hally.Domain.Mood;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record EasyMoodBody(string Mood, List<string> Reasons, DateTimeOffset At);
public record EasyHomeMoodBody(Guid PersonId, bool CheckedIn, string? Mood, List<string>? MoodReasons, DateTimeOffset? MoodAt, Guid? RelationOfUserId);
public record ElderMoodStatusBody(Guid PersonId, DateTimeOffset? CheckedInAt, bool Late, string? Mood, List<string>? MoodReasons);
public record ElderNudgeBody(DateOnly Date, string Mood, string? Reason, int HardDays);
public record ElderMoodWeekBody(DateOnly Today, List<MoodDayBody> Days, string? TopReason, ElderNudgeBody? Nudge);

/// <summary>Kolay mod "Bugün nasılsın?": three answers, any of them is the day's "İyiyim"; "İyi değilim" tells the
/// adults allowed to see health data, nobody else.</summary>
[Collection(ApiCollection.Name)]
public class ElderMoodTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Owner, HttpClient Carer, Guid CarerId, string F, Guid FamilyId, Guid AytenId, HttpClient Phone)> SetUpAsync()
    {
        var owner = await api.SignInAsync(Email(), "Güler Şeker");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var invite = (await (await owner.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver" })).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var carer = await api.SignInAsync(Email(), "Zeynep");
        await carer.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var carerId = (await carer.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        var ayten = (await (await owner.PostIdempotentAsync($"{f}/children",
            new { firstName = "Ayten", birthYear = 1948, kind = "Elder", relation = "Mother", consent = true })).Content.ReadFromJsonAsync<PersonBody>())!;
        var code = (await (await owner.PostAsync($"{f}/children/{ayten.Id}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code })).Content.ReadFromJsonAsync<PairResultBody>())!;
        var phone = api.CreateClient();
        phone.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        return (owner, carer, carerId, f, family.Id, ayten.Id, phone);
    }

    private async Task<List<Notification>> UnwellNotes(Guid familyId)
    {
        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        return await db.Notifications.AsNoTracking().Where(n => n.FamilyId == familyId && n.Kind == NotificationKind.ElderUnwell).ToListAsync();
    }

    [Fact]
    public async Task Not_well_checks_in_and_tells_only_adults_who_may_see_health()
    {
        var (owner, carer, carerId, f, familyId, aytenId, phone) = await SetUpAsync();
        var ownerId = (await owner.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;

        (await phone.PostAsJsonAsync("/api/v1/elder/mood", new { mood = "Sad" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "relatives answer Good, Okay or Unwell");
        (await phone.PostAsJsonAsync("/api/v1/elder/mood", new { mood = "Unwell", reasons = new[] { "School" } })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        var res = await phone.PostAsJsonAsync("/api/v1/elder/mood", new { mood = "Unwell", reasons = new[] { "Pain" } });
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        (await res.Content.ReadFromJsonAsync<EasyMoodBody>())!.Reasons.Should().Equal("Pain");

        var home = (await phone.GetFromJsonAsync<EasyHomeMoodBody>("/api/v1/elder/home"))!;
        home.CheckedIn.Should().BeTrue("any answer is the day's İyiyim");
        home.Mood.Should().Be("Unwell");
        home.MoodReasons.Should().Equal("Pain");
        home.RelationOfUserId.Should().Be(ownerId);

        var notes = await UnwellNotes(familyId);
        notes.Select(n => n.UserId).Should().Equal([ownerId], "the caregiver has no health permission");
        notes[0].Title.Should().Be("Ayten bugün iyi hissetmiyor");
        notes[0].Body.Should().Contain("Ağrım var");

        // The caregiver sees the check-in but not the mood, and not the mood page.
        var seen = (await carer.GetFromJsonAsync<List<ElderMoodStatusBody>>($"{f}/elder-status"))!.Single();
        seen.CheckedInAt.Should().NotBeNull();
        seen.Mood.Should().BeNull();
        (await carer.GetAsync($"{f}/children/{aytenId}/moods")).IsSuccessStatusCode.Should().BeFalse();
        (await owner.GetFromJsonAsync<List<ElderMoodStatusBody>>($"{f}/elder-status"))!.Single().Mood.Should().Be("Unwell");

        // Changing the answer, or saying it again, sends nothing new.
        (await phone.PostAsJsonAsync("/api/v1/elder/mood", new { mood = "Good" })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await phone.PostAsJsonAsync("/api/v1/elder/mood", new { mood = "Unwell" })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await UnwellNotes(familyId)).Should().HaveCount(1, "one notice a day");

        // With the health permission the caregiver sees it too.
        (await owner.PutAsJsonAsync($"{f}/members/{carerId}/access", new { accessUntil = (DateTimeOffset?)null, childIds = Array.Empty<Guid>(), canSeeHealth = true }))
            .StatusCode.Should().Be(HttpStatusCode.OK);
        (await carer.GetFromJsonAsync<List<ElderMoodStatusBody>>($"{f}/elder-status"))!.Single().Mood.Should().Be("Unwell");
        (await carer.GetAsync($"{f}/children/{aytenId}/moods")).StatusCode.Should().Be(HttpStatusCode.OK);
    }

    [Fact]
    public async Task The_family_page_nudges_after_two_hard_days_and_caregivers_never_see_a_childs_mood()
    {
        var (owner, carer, carerId, f, familyId, aytenId, phone) = await SetUpAsync();
        (await phone.PostAsJsonAsync("/api/v1/elder/mood", new { mood = "Unwell", reasons = new[] { "Lonely" } })).StatusCode.Should().Be(HttpStatusCode.OK);
        var url = $"{f}/children/{aytenId}/moods";
        var week = (await owner.GetFromJsonAsync<ElderMoodWeekBody>(url))!;
        week.Days[^1].Mood.Should().Be("Unwell");
        week.Nudge.Should().BeNull("one bad day already shows on Today");

        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            var check = new MoodCheck(familyId, aytenId, week.Today.AddDays(-2), api.Clock.GetUtcNow());
            check.Answer(Mood.Unwell, [MoodReason.Pain]);
            db.MoodChecks.Add(check);
            await db.SaveChangesAsync();
        }

        week = (await owner.GetFromJsonAsync<ElderMoodWeekBody>(url))!;
        week.Nudge.Should().NotBeNull();
        week.Nudge!.HardDays.Should().Be(2);

        // A child's moods stay with the parents, even for a caregiver with the health permission.
        (await owner.PutAsJsonAsync($"{f}/members/{carerId}/access", new { accessUntil = (DateTimeOffset?)null, childIds = Array.Empty<Guid>(), canSeeHealth = true }))
            .StatusCode.Should().Be(HttpStatusCode.OK);
        var ela = (await (await owner.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        (await carer.GetAsync($"{f}/children/{ela.Id}/moods")).IsSuccessStatusCode.Should().BeFalse();
        (await carer.GetAsync(url)).StatusCode.Should().Be(HttpStatusCode.OK);

        // The weekly report counts the relative's answers.
        using (var scope = api.Services.CreateScope())
        {
            var report = await scope.ServiceProvider.GetRequiredService<WeeklyReportService>().BuildAsync(familyId, 0, "tr", default);
            report.ElderMoods.Should().ContainSingle(e => e.PersonId == aytenId && e.Unwell >= 1);
            WeeklyReportService.Body(report, "tr").Should().Contain("Ayten");
        }
    }

    [Fact]
    public async Task A_childs_phone_cannot_answer_as_a_relative()
    {
        var (owner, _, _, f, _, _, phone) = await SetUpAsync();
        var ela = (await (await owner.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var code = (await (await owner.PostAsync($"{f}/children/{ela.Id}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code })).Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        (await kid.PostAsJsonAsync("/api/v1/child/mood", new { mood = "Unwell" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await kid.PostAsJsonAsync("/api/v1/child/mood", new { mood = "Good", reasons = new[] { "Lonely" } })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await kid.PostAsJsonAsync("/api/v1/elder/mood", new { mood = "Good" })).IsSuccessStatusCode.Should().BeFalse();
        _ = phone;
    }
}
