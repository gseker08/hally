using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Health;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record DiaperEntryBody(Guid Id, Guid ChildId, string Kind, DateTimeOffset At, string? Note, string? ByName);
public record ChildDiaperStatusBody(Guid ChildId, DiaperEntryBody? Last, int Today, int WetToday, int DirtyToday);
public record DiaperDayBody(DateOnly Date, int Changes, int Wet, int Dirty);
public record ChildDiaperHistoryBody(Guid ChildId, List<DiaperDayBody> Days, List<DiaperEntryBody> Entries);
public record BabyFeedingStatusBody(Guid ChildId, FeedingEntryBody? Last, string? NextSide, int FeedsToday, int BottleMlToday,
    FeedingEntryBody? LastBreast, FeedingEntryBody? LastBottle);

/// <summary>After the birth: "Bez" (diaper log), the baby diary's last breast feed and bottle, and "Yarın aşı var".</summary>
[Collection(ApiCollection.Name)]
public class DiaperTests(HallyApiFactory api)
{
    private async Task<(HttpClient Owner, HttpClient Partner, Guid FamilyId, Guid ChildId)> FamilyWithBaby(string? timeZone = null)
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = timeZone ?? TestZones.Daytime(api.Clock) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var partner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Mert");
        await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var child = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = "Can" })).Content.ReadFromJsonAsync<ChildBody>())!;
        return (owner, partner, family.Id, child.Id);
    }

    [Fact]
    public async Task Both_parents_log_diapers_and_see_counts_and_the_last_change()
    {
        var (owner, partner, familyId, childId) = await FamilyWithBaby();
        var url = $"/api/v1/families/{familyId}/children/{childId}/diapers";
        var now = api.Clock.GetUtcNow();

        var first = await owner.PostAsJsonAsync(url, new { kind = "Wet", at = now.AddMinutes(-90) });
        first.StatusCode.Should().Be(HttpStatusCode.Created);
        var status = (await (await partner.PostAsJsonAsync(url, new { kind = "Both", note = " biraz kızarıklık " }))
            .Content.ReadFromJsonAsync<ChildDiaperStatusBody>())!;
        status.Last!.Kind.Should().Be("Both");
        status.Last.ByName.Should().Be("Mert");
        status.Last.Note.Should().Be("biraz kızarıklık");

        var all = (await owner.GetFromJsonAsync<List<ChildDiaperStatusBody>>($"/api/v1/families/{familyId}/diapers"))!.Single();
        all.Today.Should().Be(2);
        all.WetToday.Should().Be(2, "Both counts as wet too");
        all.DirtyToday.Should().Be(1);

        var history = (await owner.GetFromJsonAsync<ChildDiaperHistoryBody>($"{url}?days=3"))!;
        history.Days.Should().HaveCount(3);
        history.Days.Sum(d => d.Changes).Should().Be(2);
        history.Entries.Select(e => e.Kind).Should().Equal("Both", "Wet");

        var deleted = (await (await owner.DeleteAsync($"{url}/{history.Entries[0].Id}")).Content.ReadFromJsonAsync<ChildDiaperStatusBody>())!;
        deleted.Last!.Kind.Should().Be("Wet");
        deleted.Today.Should().Be(1);
    }

    [Fact]
    public async Task Diapers_cannot_be_in_the_future_or_too_old_and_not_for_a_relative()
    {
        var (owner, _, familyId, childId) = await FamilyWithBaby();
        var url = $"/api/v1/families/{familyId}/children/{childId}/diapers";
        var now = api.Clock.GetUtcNow();
        (await owner.PostAsJsonAsync(url, new { kind = "Wet", at = now.AddHours(1) })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await owner.PostAsJsonAsync(url, new { kind = "Wet", at = now.AddDays(-20) })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await owner.PostAsJsonAsync(url, new { kind = "Wet", note = new string('a', 201) })).StatusCode.Should().BeOneOf(HttpStatusCode.BadRequest, HttpStatusCode.UnprocessableEntity);

        var elder = (await (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/children", new { firstName = "Ayten", kind = "Elder", relation = "Mother" }))
            .Content.ReadFromJsonAsync<ChildBody>())!;
        (await owner.PostAsJsonAsync($"/api/v1/families/{familyId}/children/{elder.Id}/diapers", new { kind = "Wet" }))
            .StatusCode.Should().Be(HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task Feeding_status_keeps_the_last_breast_feed_and_bottle_apart()
    {
        var (owner, _, familyId, childId) = await FamilyWithBaby();
        var url = $"/api/v1/families/{familyId}/children/{childId}/feeding";
        var now = api.Clock.GetUtcNow();
        await owner.PostAsJsonAsync(url, new { kind = "Breast", side = "Left", minutes = 15, at = now.AddMinutes(-100) });
        await owner.PostAsJsonAsync(url, new { kind = "Bottle", amountMl = 90, at = now.AddMinutes(-20) });

        var status = (await owner.GetFromJsonAsync<List<BabyFeedingStatusBody>>($"/api/v1/families/{familyId}/feeding"))!.Single();
        status.Last!.Kind.Should().Be("Bottle");
        status.LastBreast!.Side.Should().Be("Left");
        status.LastBottle!.AmountMl.Should().Be(90);
        status.NextSide.Should().Be("Right");
    }

    [Fact]
    public async Task A_planned_vaccine_is_reminded_the_day_before_to_the_parents_only()
    {
        // The test clock starts at noon in Istanbul, after the 09:00 send time.
        var (owner, partner, familyId, childId) = await FamilyWithBaby("Europe/Istanbul");
        await owner.GiveHealthConsentAsync(familyId, childId);
        var invite = (await (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/invitations", new { role = "caregiver" }))
            .Content.ReadFromJsonAsync<InvitationBody>())!;
        var selin = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Selin");
        (await selin.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();

        var local = TimeZoneInfo.ConvertTime(api.Clock.GetUtcNow(), TimeZoneInfo.FindSystemTimeZoneById("Europe/Istanbul"));
        var today = DateOnly.FromDateTime(local.DateTime);
        var url = $"/api/v1/families/{familyId}/children/{childId}/health/vaccines";
        (await owner.PostAsJsonAsync(url, new { name = "Hepatit B 2. doz", dueOn = today.AddDays(1) })).EnsureSuccessStatusCode();
        (await owner.PostAsJsonAsync(url, new { name = "BCG", dueOn = today.AddDays(5) })).EnsureSuccessStatusCode();

        async Task<int> Run()
        {
            using var scope = api.Services.CreateScope();
            return await scope.ServiceProvider.GetRequiredService<VaccineDueJob>().RunAsync(default);
        }

        (await Run()).Should().BeGreaterThanOrEqualTo(2);
        (await Run()).Should().Be(0, "once per vaccine and person");

        foreach (var parent in new[] { owner, partner })
        {
            var inbox = (await parent.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!;
            inbox.Items.Where(n => n.Kind == "VaccineDue").Should().ContainSingle().Which.Title.Should().Be("Yarın aşı var: Can · Hepatit B 2. doz");
        }

        (await selin.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().NotContain(n => n.Kind == "VaccineDue",
            "a caregiver without the health permission does not see the health card");
    }
}
