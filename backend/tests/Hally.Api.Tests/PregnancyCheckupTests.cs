using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record CheckupQuestionBody(Guid Id, string Text, bool Done);
public record CheckupBody(Guid Id, string Kind, string Title, DateTimeOffset At, string? Doctor, string? Place, List<int> RemindMinutes, Guid? DriverUserId,
    string? Result, List<CheckupQuestionBody> Questions, Guid CreatedByUserId);

/// <summary>"Kontroller ve testler": only the pregnant person and those who see everything know about a check-up.</summary>
[Collection(ApiCollection.Name)]
public class PregnancyCheckupTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Guler, HttpClient Mert, Guid MertId, string Url, Guid PregnancyId)> FamilyAsync()
    {
        var guler = await api.SignInAsync(Email(), "Güler");
        var family = (await (await guler.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = TestZones.Daytime(api.Clock) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var invite = (await (await guler.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var mert = await api.SignInAsync(Email(), "Mert");
        (await mert.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();
        var members = (await guler.GetFromJsonAsync<List<MemberBody>>($"{f}/members"))!;
        var today = FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), family.TimeZoneId);
        var p = (await (await guler.PostIdempotentAsync($"{f}/pregnancies", new { nickname = "Fıstık", dueDate = today.AddDays(112), consent = true }))
            .Content.ReadFromJsonAsync<BabiesBody>())!;
        return (guler, mert, members.Single(m => m.DisplayName == "Mert").UserId, f, p.Id);
    }

    private async Task ShareAsync(HttpClient guler, string url, Guid pregnancyId, Guid mertId, string? view) =>
        (await guler.PutAsJsonAsync($"{url}/pregnancies/{pregnancyId}/sharing",
            new { viewers = view is null ? [] : new[] { new { userId = mertId, view } }, showToChildren = false })).EnsureSuccessStatusCode();

    private async Task<int> Dispatch()
    {
        using var scope = api.Services.CreateScope();
        return await scope.ServiceProvider.GetRequiredService<ReminderDispatcher>().RunAsync(default);
    }

    [Fact]
    public async Task Only_the_pregnant_person_and_full_viewers_see_check_ups()
    {
        var (guler, mert, mertId, url, pid) = await FamilyAsync();
        var checkups = $"{url}/pregnancies/{pid}/checkups";
        var at = api.Clock.GetUtcNow().AddDays(3);
        (await guler.PostIdempotentAsync(checkups, new { kind = "Nope", title = "X", at })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await guler.PostIdempotentAsync(checkups, new { kind = "Test", title = "Şeker", at, remindMinutes = new[] { 30 } }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "only the offered reminders");

        var res = await guler.PostIdempotentAsync(checkups,
            new { kind = "Test", title = "Şeker yükleme testi", at, doctor = "Dr. Kaya", place = "Merkez Hst.", remindMinutes = new[] { 120, 1440 } });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var c = (await res.Content.ReadFromJsonAsync<CheckupBody>())!;
        c.RemindMinutes.Should().Equal(1440, 120);

        (await mert.GetAsync(checkups)).StatusCode.Should().Be(HttpStatusCode.NotFound, "not shared with him");
        (await mert.GetFromJsonAsync<List<ReminderBody>>($"{url}/reminders"))!.Should().BeEmpty("check-up reminders are not listed for the family");
        (await mert.PostIdempotentAsync($"{url}/reminders", new { target = "PregnancyCheckup", targetId = c.Id, fireAt = at.AddHours(-1) }))
            .StatusCode.Should().Be(HttpStatusCode.BadRequest);

        await ShareAsync(guler, url, pid, mertId, "Countdown");
        (await mert.GetAsync(checkups)).StatusCode.Should().Be(HttpStatusCode.NotFound, "the countdown is not enough");

        await ShareAsync(guler, url, pid, mertId, "Full");
        (await mert.GetFromJsonAsync<List<CheckupBody>>(checkups))!.Single().Doctor.Should().Be("Dr. Kaya");
    }

    [Fact]
    public async Task Reminders_reach_only_whoever_sees_everything_when_they_fire()
    {
        var (guler, mert, mertId, url, pid) = await FamilyAsync();
        await ShareAsync(guler, url, pid, mertId, "Full");
        var checkups = $"{url}/pregnancies/{pid}/checkups";
        var at = api.Clock.GetUtcNow().AddHours(5);
        var c = (await (await guler.PostIdempotentAsync(checkups, new { kind = "Routine", title = "Rutin kontrol", at, remindMinutes = new[] { 120, 1440 } }))
            .Content.ReadFromJsonAsync<CheckupBody>())!;

        // The day-before one is already in the past: only the two-hours-before reminder is scheduled. Before it fires she
        // stops sharing with Mert, so only she hears it.
        await ShareAsync(guler, url, pid, mertId, null);
        api.Clock.Advance(TimeSpan.FromHours(3.1));
        try
        {
            await Dispatch();
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromHours(-3.1));
        }

        var mine = (await guler.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Where(n => n.Kind == "PregnancyCheckup").ToList();
        mine.Should().ContainSingle().Which.TargetId.Should().Be(pid);
        mine[0].Title.Should().Contain("Rutin kontrol");
        (await mert.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().NotContain(n => n.Kind == "PregnancyCheckup");

        // Moving it reschedules; deleting it leaves nothing to send.
        (await guler.PutAsJsonAsync($"{checkups}/{c.Id}", new { kind = "Routine", title = "Rutin kontrol", at = at.AddDays(2), remindMinutes = new[] { 60 } }))
            .EnsureSuccessStatusCode();
        (await guler.DeleteAsync($"{checkups}/{c.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
    }

    [Fact]
    public async Task Ride_questions_and_result()
    {
        var (guler, mert, mertId, url, pid) = await FamilyAsync();
        await ShareAsync(guler, url, pid, mertId, "Full");
        var checkups = $"{url}/pregnancies/{pid}/checkups";
        var c = (await (await mert.PostIdempotentAsync(checkups, new { kind = "Ultrasound", title = "Ultrason (2. düzey)", at = api.Clock.GetUtcNow().AddDays(5) }))
            .Content.ReadFromJsonAsync<CheckupBody>())!;
        var one = $"{checkups}/{c.Id}";

        (await guler.PostAsync($"{one}/ride", null)).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "someone else takes her");
        var ride = (await (await mert.PostAsync($"{one}/ride", null)).Content.ReadFromJsonAsync<CheckupBody>())!;
        ride.DriverUserId.Should().Be(mertId);
        (await guler.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .ContainSingle(n => n.Kind == "PregnancyRide").Which.Title.Should().Contain("Mert");
        (await (await guler.DeleteAsync($"{one}/ride")).Content.ReadFromJsonAsync<CheckupBody>())!.DriverUserId.Should().BeNull();

        var q = (await (await guler.PostAsJsonAsync($"{one}/questions", new { text = "Demir ilacına devam mı?" })).Content.ReadFromJsonAsync<CheckupBody>())!
            .Questions.Single();
        (await (await mert.PutAsJsonAsync($"{one}/questions/{q.Id}", new { done = true })).Content.ReadFromJsonAsync<CheckupBody>())!
            .Questions.Single().Done.Should().BeTrue();
        (await (await guler.PutAsJsonAsync($"{one}/result", new { result = "Her şey yolunda" })).Content.ReadFromJsonAsync<CheckupBody>())!
            .Result.Should().Be("Her şey yolunda");
        (await (await guler.DeleteAsync($"{one}/questions/{q.Id}")).Content.ReadFromJsonAsync<CheckupBody>())!.Questions.Should().BeEmpty();

        // Mert wrote it down, so he may delete it; Güler may delete anything in her record.
        (await mert.DeleteAsync(one)).StatusCode.Should().Be(HttpStatusCode.NoContent);
    }
}
