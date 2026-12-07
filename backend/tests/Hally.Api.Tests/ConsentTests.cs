using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using FluentAssertions;
using Hally.Domain.Privacy;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record HealthConsentStateBody(Guid FamilyId, Guid ChildId, string Name, bool IsElder, string State, string? Mode, DateTimeOffset? At,
    DateTimeOffset? DeleteAt, string? ByName = null, bool ByMe = false);
public record ConsentRowBody(string Kind, string Action, Guid? FamilyId, Guid? ChildId, string? ChildName, string? Mode, string TextVersion, DateTimeOffset At);
public record ConsentsBody(DateTimeOffset? Ai, List<HealthConsentStateBody> Health, List<ConsentRowBody> History);
public record EasyHomeConsentBody(Guid PersonId, string Consent, string? AskedBy);

/// <summary>Consent records (KVKK): AI consent kept on the server, health consent before a child's or relative's first
/// health record, and the relative's own "Evet"/"Hayır" on their Kolay mod phone.</summary>
[Collection(ApiCollection.Name)]
public class ConsentTests(HallyApiFactory api)
{
    private static async Task<JsonElement> Problem(HttpResponseMessage res) => await res.Content.ReadFromJsonAsync<JsonElement>();

    private async Task<(HttpClient Owner, Guid FamilyId)> FamilyAsync(bool aiConsent = true)
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler", aiConsent: aiConsent);
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        return (owner, family.Id);
    }

    private static object Med(Guid childId) => new { childId, name = "Parol", dose = "5 ml", minIntervalMinutes = 240 };

    [Fact]
    public async Task A_childs_first_health_record_asks_for_the_parents_consent_and_withdrawing_deletes_the_records()
    {
        var (owner, familyId) = await FamilyAsync();
        var f = $"/api/v1/families/{familyId}";
        var ela = (await (await owner.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;

        var res = await owner.PostIdempotentAsync($"{f}/medications", Med(ela.Id));
        res.StatusCode.Should().Be(HttpStatusCode.Conflict);
        var problem = await Problem(res);
        problem.GetProperty("code").GetString().Should().Be("health.consent_required");
        problem.GetProperty("childId").GetGuid().Should().Be(ela.Id);
        (await owner.PutAsJsonAsync($"{f}/children/{ela.Id}/health/profile", new { bloodType = "A+" })).StatusCode.Should().Be(HttpStatusCode.Conflict);

        var given = await owner.PostAsJsonAsync($"{f}/children/{ela.Id}/health-consent", new { mode = "parent", version = "2026-12-07" });
        given.StatusCode.Should().Be(HttpStatusCode.OK);
        (await given.Content.ReadFromJsonAsync<HealthConsentStateBody>())!.State.Should().Be("given");
        (await owner.PostIdempotentAsync($"{f}/medications", Med(ela.Id))).StatusCode.Should().Be(HttpStatusCode.Created);

        var mine = (await owner.GetFromJsonAsync<ConsentsBody>("/api/v1/me/consents"))!;
        mine.Health.Should().ContainSingle(h => h.ChildId == ela.Id).Which.Should().Match<HealthConsentStateBody>(h => h.Mode == "parent" && h.ByMe && h.ByName == "Güler");
        mine.History.Should().Contain(r => r.Kind == "Health" && r.Action == "Given" && r.ChildName == "Ela" && r.TextVersion == "2026-12-07");

        (await owner.DeleteAsync($"{f}/children/{ela.Id}/health-consent")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await owner.GetFromJsonAsync<List<JsonElement>>($"{f}/medications"))!.Should().BeEmpty("withdrawing deletes the records");
        (await owner.PostIdempotentAsync($"{f}/medications", Med(ela.Id))).StatusCode.Should().Be(HttpStatusCode.Conflict);
        (await owner.GetFromJsonAsync<ConsentsBody>("/api/v1/me/consents"))!.History.Should().Contain(r => r.Action == "Withdrawn");
    }

    [Fact]
    public async Task Only_a_parent_changes_a_health_consent()
    {
        var (owner, familyId) = await FamilyAsync();
        var f = $"/api/v1/families/{familyId}";
        var ela = (await (await owner.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var invite = (await (await owner.PostIdempotentAsync($"{f}/invitations", new { role = "Caregiver" })).Content.ReadFromJsonAsync<InvitationBody>())!;
        var nanny = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Bakıcı");
        (await nanny.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).IsSuccessStatusCode.Should().BeTrue();

        var res = await nanny.PostAsJsonAsync($"{f}/children/{ela.Id}/health-consent", new { mode = "parent" });
        res.StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task The_AI_service_needs_the_callers_own_consent_on_the_server()
    {
        var (owner, familyId) = await FamilyAsync(aiConsent: false);
        var res = await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/assistant/messages", new { text = "Yarın ne var?" });
        res.StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await Problem(res)).GetProperty("code").GetString().Should().Be("ai.consent_required");

        (await owner.PutAsJsonAsync("/api/v1/me/consents/ai", new { granted = true, version = "2026-12-07" })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/assistant/messages", new { text = "Yarın ne var?" })).StatusCode
            .Should().NotBe(HttpStatusCode.Forbidden);

        (await owner.PutAsJsonAsync("/api/v1/me/consents/ai", new { granted = false })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        var mine = (await owner.GetFromJsonAsync<ConsentsBody>("/api/v1/me/consents"))!;
        mine.Ai.Should().BeNull();
        mine.History.Where(r => r.Kind == "Ai").Select(r => r.Action).Should().Equal("Withdrawn", "Given");

        // The AI log leaves with the account.
        var userId = await UserIdAsync(owner);
        (await owner.DeleteAsync("/api/v1/me?confirm=true")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        (await db.ConsentRecords.AnyAsync(r => r.UserId == userId)).Should().BeFalse();
    }

    [Fact]
    public async Task A_relative_who_says_no_on_their_phone_stops_tracking_and_their_records_go_after_seven_days()
    {
        var (owner, familyId) = await FamilyAsync();
        var f = $"/api/v1/families/{familyId}";
        var ayten = (await (await owner.PostIdempotentAsync($"{f}/children",
            new { firstName = "Ayten", birthYear = 1948, kind = "Elder", relation = "Mother", consentMode = "self" })).Content.ReadFromJsonAsync<PersonBody>())!;
        (await owner.GetFromJsonAsync<ConsentsBody>("/api/v1/me/consents"))!.Health.Single(h => h.ChildId == ayten.Id).State.Should().Be("pending");
        // While the question waits on their phone the family can already set up the medicines.
        (await owner.PostIdempotentAsync($"{f}/medications", Med(ayten.Id))).StatusCode.Should().Be(HttpStatusCode.Created);

        var code = (await (await owner.PostAsync($"{f}/children/{ayten.Id}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code, deviceName = "Annemin telefonu" }))
            .Content.ReadFromJsonAsync<PairResultBody>())!;
        var phone = api.CreateClient();
        phone.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        var home = (await phone.GetFromJsonAsync<EasyHomeConsentBody>("/api/v1/elder/home"))!;
        home.Consent.Should().Be("pending");
        home.AskedBy.Should().Be("Güler");

        var no = await phone.PostAsJsonAsync("/api/v1/elder/consent", new { accept = false, version = "2026-12-07" });
        no.StatusCode.Should().Be(HttpStatusCode.OK);
        (await no.Content.ReadFromJsonAsync<HealthConsentStateBody>())!.DeleteAt.Should().NotBeNull();
        (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items
            .Should().ContainSingle(n => n.Kind == "ConsentDeclined").Which.Title.Should().Contain("Ayten");

        var blocked = await owner.PostIdempotentAsync($"{f}/medications", Med(ayten.Id));
        blocked.StatusCode.Should().Be(HttpStatusCode.Conflict);
        (await Problem(blocked)).GetProperty("code").GetString().Should().Be("health.consent_declined");
        (await phone.PostAsJsonAsync("/api/v1/elder/measurements", new { kind = "BloodPressure", value = 120, value2 = 80 })).StatusCode
            .Should().Be(HttpStatusCode.Conflict);
        // Only the relative can undo their own "Hayır".
        (await owner.PostAsJsonAsync($"{f}/children/{ayten.Id}/health-consent", new { mode = "attested" })).StatusCode.Should().Be(HttpStatusCode.Conflict);

        // Within the 7 days nothing is deleted yet.
        await RunRetentionAsync();
        (await owner.GetFromJsonAsync<List<JsonElement>>($"{f}/medications"))!.Should().HaveCount(1);

        // 8 days later the records go; the "Hayır" stays.
        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            var past = api.Clock.GetUtcNow().AddDays(-8);
            await db.Children.Where(c => c.Id == ayten.Id).ExecuteUpdateAsync(s => s.SetProperty(c => c.ConsentDeclinedAt, past));
        }

        await RunRetentionAsync();
        (await owner.GetFromJsonAsync<List<JsonElement>>($"{f}/medications"))!.Should().BeEmpty();
        (await owner.PostIdempotentAsync($"{f}/medications", Med(ayten.Id))).StatusCode.Should().Be(HttpStatusCode.Conflict);

        // Changing their mind on the phone opens tracking again.
        (await phone.PostAsJsonAsync("/api/v1/elder/consent", new { accept = true })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await owner.PostIdempotentAsync($"{f}/medications", Med(ayten.Id))).StatusCode.Should().Be(HttpStatusCode.Created);
        var history = (await owner.GetFromJsonAsync<ConsentsBody>("/api/v1/me/consents"))!.History.Where(r => r.ChildId == ayten.Id).ToList();
        history.Select(r => r.Action).Should().Equal("Given", "Declined");
        history[0].Mode.Should().Be("self");
    }

    [Fact]
    public async Task A_relative_added_with_the_parents_statement_is_recorded_as_attested()
    {
        var (owner, familyId) = await FamilyAsync();
        var ayten = (await (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/children",
            new { firstName = "Ayten", birthYear = 1948, kind = "Elder", relation = "Mother", consent = true, consentMode = "attested" }))
            .Content.ReadFromJsonAsync<PersonBody>())!;
        var mine = (await owner.GetFromJsonAsync<ConsentsBody>("/api/v1/me/consents"))!;
        mine.Health.Single(h => h.ChildId == ayten.Id).Should().Match<HealthConsentStateBody>(h => h.State == "given" && h.Mode == "attested");
        mine.History.Should().ContainSingle(r => r.ChildId == ayten.Id && r.Action == "Given" && r.Mode == "attested");
    }

    private async Task RunRetentionAsync()
    {
        using var scope = api.Services.CreateScope();
        await scope.ServiceProvider.GetRequiredService<Hally.Api.Features.Notifications.RetentionJob>().RunAsync(default);
    }

    private static async Task<Guid> UserIdAsync(HttpClient client) =>
        (await client.GetFromJsonAsync<JsonElement>("/api/v1/me")).GetProperty("id").GetGuid();
}
