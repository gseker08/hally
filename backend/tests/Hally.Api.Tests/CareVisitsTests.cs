using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Elder;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record VisitPlanBody(Guid Id, string Day, Guid UserId, string UserName, string Kind, string? Note, DateTimeOffset? DoneAt);
public record VisitLogBody(Guid Id, Guid UserId, string UserName, string Kind, string? Note, DateTimeOffset At);
public record VisitsBody(Guid PersonId, List<VisitPlanBody> Plan, DateTimeOffset? LastVisitAt, DateTimeOffset? LastCallAt, List<VisitLogBody> Recent);
public record QuestionBody(Guid Id, string Text, bool Done);
public record ElderAppointmentBody(Guid Id, string Title, List<QuestionBody> Questions, string? AfterNote);
public record ContactBody(string Name, string? Relation, string Phone);
public record ElderHealthBody(Guid ChildId, List<ElderAppointmentBody> Appointments, List<ContactBody> Contacts);
public record EmergencyMedBody(string Name, string? Dose, List<string> Times);
public record EmergencyCardBody(Guid PersonId, string FirstName, int? Age, string? BloodType, string? Allergies, List<EmergencyMedBody> Medications,
    List<ContactBody> Contacts);

/// <summary>PR 5 of "Yakınım": the visit rota, the doctor's question list and the emergency card. The test clock starts at noon in Istanbul.</summary>
[Collection(ApiCollection.Name)]
public class CareVisitsTests(HallyApiFactory api)
{
    private async Task<int> RunVisits()
    {
        using var scope = api.Services.CreateScope();
        return await scope.ServiceProvider.GetRequiredService<CareVisitJob>().RunAsync(default);
    }

    private async Task<(HttpClient Owner, Guid OwnerId, HttpClient Partner, Guid PartnerId, Guid FamilyId, PersonBody Ayten)> SetUpAsync()
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler Şeker");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var partner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Mert Şeker", "en");
        await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var ayten = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/children",
            new { firstName = "Ayten", birthYear = 1948, kind = "Elder", relation = "Mother", consent = true })).Content.ReadFromJsonAsync<PersonBody>())!;
        var ownerId = (await owner.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        var partnerId = (await partner.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        return (owner, ownerId, partner, partnerId, family.Id, ayten);
    }

    [Fact]
    public async Task The_rota_reminds_whose_turn_it_is_and_the_family_hears_when_nobody_visited()
    {
        var (owner, ownerId, partner, partnerId, familyId, ayten) = await SetUpAsync();
        var url = $"/api/v1/families/{familyId}/children/{ayten.Id}/visits";
        var today = TimeZoneInfo.ConvertTime(api.Clock.GetUtcNow(), TimeZoneInfo.FindSystemTimeZoneById("Europe/Istanbul")).DayOfWeek;

        (await owner.PutAsJsonAsync($"{url}/plan", new { items = new[] { new { day = today, userId = Guid.NewGuid(), kind = "Call" } } }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "everyone on the rota is in the family");
        var res = await owner.PutAsJsonAsync($"{url}/plan", new
        {
            items = new object[]
            {
                new { day = today, userId = partnerId, kind = "Call" },
                new { day = today, userId = ownerId, kind = "Visit", note = "Pazar kahvaltısı" },
            },
        });
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        var visits = (await res.Content.ReadFromJsonAsync<VisitsBody>())!;
        visits.Plan.Should().HaveCount(2);
        visits.Plan.Single(p => p.Kind == "Call").UserName.Should().Be("Mert");

        // The owner already visited today: no reminder for them, and the week shows it as done.
        visits = (await (await owner.PostAsJsonAsync($"{url}/done", new { kind = "Visit" })).Content.ReadFromJsonAsync<VisitsBody>())!;
        await RunVisits();
        var partnerTurn = (await partner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .ContainSingle(n => n.Kind == "VisitTurn").Subject;
        partnerTurn.Title.Should().Be("It's your turn to call Ayten today");
        partnerTurn.TargetId.Should().Be(ayten.Id);

        (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().NotContain(n => n.Kind == "VisitTurn");
        visits.Plan.Single(p => p.Kind == "Visit").DoneAt.Should().NotBeNull();
        visits.LastVisitAt.Should().NotBeNull();
        visits.Recent.Should().ContainSingle().Which.UserName.Should().Be("Güler");
        await RunVisits();
        (await partner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Count(n => n.Kind == "VisitTurn").Should().Be(1, "once a day");

        // Eight days without a visit: the family hears about it once.
        api.Clock.Advance(TimeSpan.FromDays(8));
        try
        {
            await RunVisits();
            await RunVisits();
            var overdue = (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Where(n => n.Kind == "VisitOverdue").ToList();
            overdue.Should().ContainSingle().Which.Title.Should().Be("Ayten · 8 gündür ziyaret yok");
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromDays(-8));
        }

        var log = visits.Recent.Single();
        (await owner.DeleteFromJsonAsync<VisitsBody>($"{url}/log/{log.Id}"))!.Recent.Should().BeEmpty();
    }

    [Fact]
    public async Task Questions_for_the_doctor_an_after_note_and_the_emergency_card()
    {
        var (owner, _, partner, _, familyId, ayten) = await SetUpAsync();
        var health = $"/api/v1/families/{familyId}/children/{ayten.Id}/health";
        (await owner.PutAsJsonAsync($"{health}/profile", new { bloodType = "A+", allergies = "Penisilin", conditions = "Tansiyon" })).IsSuccessStatusCode.Should().BeTrue();
        var medRes = await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/medications",
            new { childId = ayten.Id, name = "Beloc", dose = "50 mg", minIntervalMinutes = 240, times = new[] { "08:00", "20:00" } });
        medRes.IsSuccessStatusCode.Should().BeTrue();
        var medId = (await medRes.Content.ReadFromJsonAsync<PlanBody>())!.Id;
        var card = (await (await owner.PostAsJsonAsync($"{health}/appointments",
            new { title = "Kardiyoloji", startsAt = api.Clock.GetUtcNow().AddDays(3) })).Content.ReadFromJsonAsync<ElderHealthBody>())!;
        var appt = card.Appointments.Single();

        card = (await (await partner.PostAsJsonAsync($"{health}/appointments/{appt.Id}/questions", new { text = "Beloc dozu düşürülebilir mi?" }))
            .Content.ReadFromJsonAsync<ElderHealthBody>())!;
        var q = card.Appointments.Single().Questions.Single();
        (await owner.PostAsJsonAsync($"{health}/appointments/{appt.Id}/questions", new { text = "" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        card = (await (await owner.PutAsJsonAsync($"{health}/appointments/{appt.Id}/questions/{q.Id}", new { done = true }))
            .Content.ReadFromJsonAsync<ElderHealthBody>())!;
        card.Appointments.Single().Questions.Single().Done.Should().BeTrue();
        card = (await (await owner.PutAsJsonAsync($"{health}/appointments/{appt.Id}/note", new { note = "Doz aynı, 3 ay sonra kontrol." }))
            .Content.ReadFromJsonAsync<ElderHealthBody>())!;
        card.Appointments.Single().AfterNote.Should().Be("Doz aynı, 3 ay sonra kontrol.");

        (await owner.PutAsJsonAsync($"{health}/contacts", new { items = new[] { new { name = "Mert", relation = "Oğlu", phone = "x" } } }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "a phone needs digits");
        card = (await (await owner.PutAsJsonAsync($"{health}/contacts", new
        {
            items = new[] { new { name = "Mert", relation = "Oğlu", phone = "+90 532 000 00 00" }, new { name = "Güler", relation = (string?)null, phone = "0533 111 22 33" } },
        })).Content.ReadFromJsonAsync<ElderHealthBody>())!;
        card.Contacts.Select(c => c.Name).Should().Equal("Mert", "Güler");

        var emergencyUrl = $"/api/v1/families/{familyId}/children/{ayten.Id}/emergency-card";
        var emergency = (await partner.GetFromJsonAsync<EmergencyCardBody>(emergencyUrl))!;
        emergency.BloodType.Should().Be("A+");
        emergency.Medications.Should().ContainSingle().Which.Times.Should().Equal("08:00", "20:00");
        emergency.Contacts.Should().HaveCount(2);
        emergency.Age.Should().BeGreaterThan(70);

        (await owner.PostAsJsonAsync($"{emergencyUrl}/share", new { hours = 100 })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        var share = (await (await owner.PostAsJsonAsync($"{emergencyUrl}/share", new { })).Content.ReadFromJsonAsync<ShareCreatedBody>())!;
        share.ShareText.Should().StartWith("Ayten için acil durum kartı");
        (share.ExpiresAt - api.Clock.GetUtcNow()).Should().BeCloseTo(TimeSpan.FromHours(24), TimeSpan.FromMinutes(1));

        var anonymous = api.CreateClient(new WebApplicationFactoryClientOptions { AllowAutoRedirect = false });
        var path = new Uri(share.Url).AbsolutePath;
        var page = await anonymous.GetAsync(path);
        page.StatusCode.Should().Be(HttpStatusCode.OK);
        var html = await page.Content.ReadAsStringAsync();
        html.Should().Contain("Acil durum kartı").And.Contain("Penisilin").And.Contain("Beloc").And.Contain("tel:&#x2B;905320000000");
        (await anonymous.PostAsync($"{path}/tasks/{Guid.NewGuid()}/done", null)).StatusCode.Should().Be(HttpStatusCode.NotFound, "the card has no helper actions");

        api.Clock.Advance(TimeSpan.FromHours(25));
        try
        {
            (await anonymous.GetAsync(path)).StatusCode.Should().Be(HttpStatusCode.Gone);
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromHours(-25));
        }

        // The schedule job is shared by every test: leave no planned doses behind.
        (await owner.DeleteAsync($"/api/v1/families/{familyId}/medications/{medId}")).IsSuccessStatusCode.Should().BeTrue();
    }
}
