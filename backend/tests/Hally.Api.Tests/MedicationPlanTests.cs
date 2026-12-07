using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Medications;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record SlotBody(string Time, DateTimeOffset At, DoseBody? Dose, bool Missed);
public record PlanBody(Guid Id, string Name, List<string> Times, int? Stock, int UnitsPerDose, int? DaysLeft, List<SlotBody> Today, DoseBody? LastDose);

/// <summary>"Saatli plan": fixed daily times, a reminder at each, "işaretlenmedi" 30 minutes later, and the box count.
/// The test clock starts at noon in Istanbul.</summary>
[Collection(ApiCollection.Name)]
public class MedicationPlanTests(HallyApiFactory api)
{
    private async Task<int> Run()
    {
        using var scope = api.Services.CreateScope();
        return await scope.ServiceProvider.GetRequiredService<MedicationScheduleJob>().RunAsync(default);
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
    public async Task Planned_times_remind_then_flag_a_missed_dose_and_the_box_count_warns_once()
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var partner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Mert", "en");
        await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var ayten = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/children",
            new { firstName = "Ayten", birthYear = 1948, kind = "Elder", relation = "Mother", consent = true })).Content.ReadFromJsonAsync<PersonBody>())!;
        await owner.GiveHealthConsentAsync(family.Id, ayten.Id);
        var baseUrl = $"/api/v1/families/{family.Id}/medications";

        (await owner.PostIdempotentAsync(baseUrl, new { childId = ayten.Id, name = "Beloc", minIntervalMinutes = 240, times = new[] { "25:00" } }))
            .StatusCode.Should().Be(HttpStatusCode.BadRequest);

        var res = await owner.PostIdempotentAsync(baseUrl,
            new { childId = ayten.Id, name = "Beloc", dose = "50 mg", minIntervalMinutes = 240, times = new[] { "20:00", "08:00", "13:00" }, stock = 30 });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var med = (await res.Content.ReadFromJsonAsync<PlanBody>())!;
        med.Times.Should().Equal("08:00", "13:00", "20:00");
        med.DaysLeft.Should().Be(10);
        med.Today.Select(s => (s.Time, s.Missed)).Should().Equal(("08:00", true), ("13:00", false), ("20:00", false));

        // Given at noon: it covers the closest open time, 13:00, and takes one tablet from the box.
        var given = (await (await owner.PostAsJsonAsync($"{baseUrl}/{med.Id}/doses", new { })).Content.ReadFromJsonAsync<PlanBody>())!;
        given.Today.Single(s => s.Time == "13:00").Dose.Should().NotBeNull();
        given.Stock.Should().Be(29);

        await WithClockAdvanced(TimeSpan.FromMinutes(61), async () => (await Run()).Should().Be(0, "13:00 is done and 08:00 is old news"));
        await WithClockAdvanced(TimeSpan.FromHours(8).Add(TimeSpan.FromMinutes(1)), async () =>
        {
            (await Run()).Should().Be(2, "20:00 reminder for both adults");
            (await Run()).Should().Be(0);
        });
        await WithClockAdvanced(TimeSpan.FromHours(8).Add(TimeSpan.FromMinutes(31)), async () =>
        {
            (await Run()).Should().Be(2, "20:00 not marked after 30 minutes");
            (await Run()).Should().Be(0);
            var now = (await owner.GetFromJsonAsync<List<PlanBody>>(baseUrl))!.Single();
            now.Today.Single(s => s.Time == "20:00").Missed.Should().BeTrue();
        });
        var inbox = (await partner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!;
        inbox.Items.Should().ContainSingle(n => n.Kind == "MedicationMissed").Which.Title.Should().Be("Ayten · 20:00 dose not marked");
        inbox.Items.Should().ContainSingle(n => n.Kind == "MedicationDue").Which.TargetId.Should().Be(med.Id);

        // A new count that lasts a week or less: one warning per count.
        var counted = (await (await owner.PutAsJsonAsync($"{baseUrl}/{med.Id}/stock", new { stock = 15 })).Content.ReadFromJsonAsync<PlanBody>())!;
        counted.DaysLeft.Should().Be(5);
        await WithClockAdvanced(TimeSpan.FromMinutes(5), async () =>
        {
            (await Run()).Should().Be(2);
            (await Run()).Should().Be(0);
        });
        (await partner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .ContainSingle(n => n.Kind == "MedicationRefill").Which.Title.Should().Be("Beloc: 5 days left");

        // Undoing a dose puts the tablet back.
        var dose = given.LastDose!;
        (await owner.DeleteAsync($"{baseUrl}/{med.Id}/doses/{dose.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await owner.GetFromJsonAsync<List<PlanBody>>(baseUrl))!.Single().Stock.Should().Be(16);
    }

    [Fact]
    public async Task A_when_needed_medicine_keeps_its_old_behaviour()
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var ela = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        await owner.GiveHealthConsentAsync(family.Id, ela.Id);
        var med = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/medications",
            new { childId = ela.Id, name = "Ateş şurubu", minIntervalMinutes = 360 })).Content.ReadFromJsonAsync<PlanBody>())!;
        med.Times.Should().BeEmpty();
        med.Today.Should().BeEmpty();
        med.DaysLeft.Should().BeNull();
        var after = (await (await owner.PostAsJsonAsync($"/api/v1/families/{family.Id}/medications/{med.Id}/doses", new { })).Content.ReadFromJsonAsync<PlanBody>())!;
        after.LastDose.Should().NotBeNull();
        after.Stock.Should().BeNull();
    }
}
