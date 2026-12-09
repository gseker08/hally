using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Elder;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record HelpBody(Guid Id, Guid PersonId, string PersonName, double? Latitude, double? Longitude, int? Battery, Guid? HandledByUserId,
    string? HandledByName);
public record ElderStatusBody(Guid PersonId, string FirstName, string? CheckInBy, DateTimeOffset? CheckedInAt, string? CheckedInByName, bool Late,
    bool HasEasyPhone, HelpBody? ActiveHelp);
public record EasyMedBody(Guid Id, string Name, List<SlotBody> Today);
public record CodeBody(string Code);
public record ElderLocationBody(bool Sharing, bool Ask, bool CanStop, bool CanStart);
public record ElderPinBody(Guid Id, bool Sharing, bool Elder, string? Consent, double? Latitude);
public record ElderMapBody(List<ElderPinBody> People);

public record EasyHomeBody(Guid PersonId, string FirstName, string? CheckInBy, bool CheckedIn, List<EasyMedBody> Medications, HelpBody? Help);

/// <summary>Kolay mod: a relative's own phone with "İyiyim", "Aldım" and "Yardım". The test clock starts at noon in Istanbul.</summary>
[Collection(ApiCollection.Name)]
public class EasyModeTests(HallyApiFactory api)
{
    private async Task<int> RunCheckIns()
    {
        using var scope = api.Services.CreateScope();
        return await scope.ServiceProvider.GetRequiredService<ElderCheckInJob>().RunAsync(default);
    }

    private async Task<(HttpClient Owner, HttpClient Partner, Guid FamilyId, PersonBody Ayten, HttpClient Phone, string PushToken)> SetUpAsync()
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler Şeker");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var partner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Mert Şeker", "en");
        await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var ayten = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/children",
            new { firstName = "Ayten", birthYear = 1948, kind = "Elder", relation = "Mother", consent = true })).Content.ReadFromJsonAsync<PersonBody>())!;

        // A relative's phone pairs with the same code as a child's, and learns it is Kolay mod.
        var code = (await (await owner.PostAsync($"/api/v1/families/{family.Id}/children/{ayten.Id}/pairing-code", null))
            .Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code, deviceName = "Annemin telefonu" }))
            .Content.ReadFromJsonAsync<PairResultBody>())!;
        paired.Kind.Should().Be("Elder");
        var phone = api.CreateClient();
        phone.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        var pushToken = $"elder-{Guid.NewGuid():N}";
        (await phone.PutAsJsonAsync("/api/v1/child/push-token", new { token = pushToken })).IsSuccessStatusCode.Should().BeTrue();
        return (owner, partner, family.Id, ayten, phone, pushToken);
    }

    [Fact]
    public async Task Help_rings_every_adult_and_the_first_one_takes_it()
    {
        var (owner, partner, familyId, ayten, phone, pushToken) = await SetUpAsync();
        var res = await phone.PostAsJsonAsync("/api/v1/elder/help", new { latitude = 41.01, longitude = 28.97, accuracy = 12, battery = 34 });
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        var help = (await res.Content.ReadFromJsonAsync<HelpBody>())!;
        help.PersonName.Should().Be("Ayten");
        help.HandledByUserId.Should().BeNull();
        (await (await phone.PostAsJsonAsync("/api/v1/elder/help", new { latitude = 41.01, longitude = 28.97 })).Content.ReadFromJsonAsync<HelpBody>())!
            .Id.Should().Be(help.Id, "a second press does not ring everyone again");

        lock (api.Push.Sent)
        {
            api.Push.Sent.Should().NotContain(s => s.Token == pushToken && s.Message.Data["kind"] == "HelpCall", "the person's own phone does not ring");
        }

        var ownerCall = (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().ContainSingle(n => n.Kind == "HelpCall").Subject;
        ownerCall.Title.Should().Be("Ayten yardım istiyor");
        (await partner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().ContainSingle(n => n.Kind == "HelpCall")
            .Which.Title.Should().Be("Ayten needs help");

        var status = (await partner.GetFromJsonAsync<List<ElderStatusBody>>($"/api/v1/families/{familyId}/elder-status"))!.Single();
        status.HasEasyPhone.Should().BeTrue();
        status.ActiveHelp!.Latitude.Should().Be(41.01);
        status.ActiveHelp.Battery.Should().Be(34);

        var taken = (await (await partner.PostAsync($"/api/v1/families/{familyId}/help-calls/{help.Id}/handle", null))
            .Content.ReadFromJsonAsync<HelpBody>())!;
        taken.HandledByName.Should().Be("Mert");
        // A second press does not steal it.
        (await (await owner.PostAsync($"/api/v1/families/{familyId}/help-calls/{help.Id}/handle", null)).Content.ReadFromJsonAsync<HelpBody>())!
            .HandledByName.Should().Be("Mert");
        (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().ContainSingle(n => n.Kind == "HelpHandled")
            .Which.Title.Should().Be("Mert, Ayten ile ilgileniyor");
        lock (api.Push.Sent)
        {
            api.Push.Sent.Should().Contain(s => s.Token == pushToken && s.Message.Data["kind"] == "HelpHandled" && s.Message.Title == "Mert ilgileniyor");
        }

        (await phone.GetFromJsonAsync<EasyHomeBody>("/api/v1/elder/home"))!.Help!.HandledByName.Should().Be("Mert");

        // A child's phone cannot raise a relative's help call.
        var kidFamily = (await (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<PersonBody>())!;
        var kidCode = (await (await owner.PostAsync($"/api/v1/families/{familyId}/children/{kidFamily.Id}/pairing-code", null))
            .Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var kidPaired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = kidCode.Code })).Content.ReadFromJsonAsync<PairResultBody>())!;
        kidPaired.Kind.Should().Be("Child");
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", kidPaired.Token);
        (await kid.PostAsJsonAsync("/api/v1/elder/help", new { })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Check_in_reminds_the_phone_then_tells_the_family()
    {
        var (owner, partner, familyId, ayten, phone, pushToken) = await SetUpAsync();
        var local = TimeZoneInfo.ConvertTime(api.Clock.GetUtcNow(), TimeZoneInfo.FindSystemTimeZoneById("Europe/Istanbul"));
        var time = local.AddMinutes(-1).ToString("HH:mm");
        (await partner.PutAsJsonAsync($"/api/v1/families/{familyId}/children/{ayten.Id}/check-in-time", new { time = "25:00" })).StatusCode
            .Should().Be(HttpStatusCode.BadRequest);
        (await owner.PutAsJsonAsync($"/api/v1/families/{familyId}/children/{ayten.Id}/check-in-time", new { time })).StatusCode
            .Should().Be(HttpStatusCode.NoContent);

        await RunCheckIns();
        lock (api.Push.Sent)
        {
            api.Push.Sent.Count(s => s.Token == pushToken && s.Message.Data["kind"] == "CheckInAsk").Should().Be(1);
        }

        await RunCheckIns();
        lock (api.Push.Sent)
        {
            api.Push.Sent.Count(s => s.Token == pushToken && s.Message.Data["kind"] == "CheckInAsk").Should().Be(1, "the phone asks once a day");
        }

        api.Clock.Advance(TimeSpan.FromMinutes(31));
        try
        {
            await RunCheckIns();
            await RunCheckIns();
            var missed = (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Where(n => n.Kind == "CheckInMissed").ToList();
            missed.Should().ContainSingle().Which.Title.Should().Be("Ayten bugün \"İyiyim\" demedi");
            (await owner.GetFromJsonAsync<List<ElderStatusBody>>($"/api/v1/families/{familyId}/elder-status"))!.Single().Late.Should().BeTrue();

            // "Konuştum, iyi" from the family settles the day.
            (await partner.PostAsync($"/api/v1/families/{familyId}/children/{ayten.Id}/check-in", null)).StatusCode.Should().Be(HttpStatusCode.NoContent);
            var status = (await owner.GetFromJsonAsync<List<ElderStatusBody>>($"/api/v1/families/{familyId}/elder-status"))!.Single();
            status.Late.Should().BeFalse();
            status.CheckedInByName.Should().Be("Mert");
            (await phone.PostAsync("/api/v1/elder/checkin", null)).StatusCode.Should().Be(HttpStatusCode.NoContent);
            (await phone.GetFromJsonAsync<EasyHomeBody>("/api/v1/elder/home"))!.CheckedIn.Should().BeTrue();
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromMinutes(-31));
        }
    }

    [Fact]
    public async Task Taken_marks_the_nearest_planned_dose_once_and_tells_the_family()
    {
        var (owner, partner, familyId, ayten, phone, _) = await SetUpAsync();
        var partnerToken = $"mert-{Guid.NewGuid():N}";
        await partner.PutAsJsonAsync("/api/v1/me/devices", new { platform = "android", token = partnerToken });
        var local = TimeZoneInfo.ConvertTime(api.Clock.GetUtcNow(), TimeZoneInfo.FindSystemTimeZoneById("Europe/Istanbul"));
        var med = (await (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/medications",
                new { childId = ayten.Id, name = "Beloc", minIntervalMinutes = 240, times = new[] { local.ToString("HH:mm") }, stock = 10 }))
            .Content.ReadFromJsonAsync<PlanBody>())!;

        var home = (await phone.GetFromJsonAsync<EasyHomeBody>("/api/v1/elder/home"))!;
        home.Medications.Should().ContainSingle().Which.Today.Should().ContainSingle().Which.Dose.Should().BeNull();

        (await phone.PostAsync($"/api/v1/elder/medications/{med.Id}/taken", null)).StatusCode.Should().Be(HttpStatusCode.NoContent);
        var again = await phone.PostAsync($"/api/v1/elder/medications/{med.Id}/taken", null);
        again.StatusCode.Should().Be(HttpStatusCode.Conflict, "a second press never records a second dose");
        (await again.Content.ReadFromJsonAsync<CodeBody>())!.Code.Should().Be("elder.already_taken");

        var plan = (await owner.GetFromJsonAsync<List<PlanBody>>($"/api/v1/families/{familyId}/medications"))!.Single();
        plan.Stock.Should().Be(9);
        plan.Today.Single().Dose!.GivenByUserId.Should().BeNull();
        plan.Today.Single().Dose!.GivenByName.Should().Be("Ayten", "she marked it herself on her own phone");
        lock (api.Push.Sent)
        {
            api.Push.Sent.Should().Contain(s => s.Token == partnerToken && s.Message.Data["kind"] == "MedicationGiven" && s.Message.Body.StartsWith("Ayten took it"));
        }

        // "Tansiyon yaz" on her own phone: outside the doctor's range, everyone hears about it.
        var url = $"/api/v1/families/{familyId}/children/{ayten.Id}/measurements";
        await owner.PutAsJsonAsync($"{url}/ranges/BloodPressure", new { min = 100, max = 140 });
        var reading = await phone.PostAsJsonAsync("/api/v1/elder/measurements", new { kind = "BloodPressure", value = 152, value2 = 90, pulse = 70 });
        reading.StatusCode.Should().Be(HttpStatusCode.Created);
        (await reading.Content.ReadFromJsonAsync<MeasurementItemBody>())!.OutOfRange.Should().BeTrue();
        (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().ContainSingle(n => n.Kind == "MeasurementAlert")
            .Which.Body.Should().EndWith("Ayten yazdı.");
        (await owner.GetFromJsonAsync<MeasurementsBody>(url))!.Items.Single().RecordedByName.Should().BeNull();
    }

    [Fact]
    public async Task Taken_long_after_the_planned_time_says_there_is_no_time_to_mark()
    {
        var (owner, _, familyId, ayten, phone, _) = await SetUpAsync();
        var local = TimeZoneInfo.ConvertTime(api.Clock.GetUtcNow(), TimeZoneInfo.FindSystemTimeZoneById("Europe/Istanbul"));
        var med = (await (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/medications",
                new { childId = ayten.Id, name = "Beloc", minIntervalMinutes = 240, times = new[] { local.AddHours(-7).ToString("HH:mm") } }))
            .Content.ReadFromJsonAsync<PlanBody>())!;

        // Seven hours late: no planned time is near, so the phone says so instead of "already marked".
        var late = await phone.PostAsync($"/api/v1/elder/medications/{med.Id}/taken", null);
        late.StatusCode.Should().Be(HttpStatusCode.Conflict);
        (await late.Content.ReadFromJsonAsync<CodeBody>())!.Code.Should().Be("elder.no_slot");
    }

    [Fact]
    public async Task A_relatives_phone_cannot_use_the_child_mode_features()
    {
        var (_, _, _, _, phone, _) = await SetUpAsync();
        (await phone.GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await phone.GetAsync("/api/v1/child/asks")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await phone.PostAsJsonAsync("/api/v1/child/screen/request", new { minutes = 15 })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        // Its own features and calling the family still work.
        (await phone.GetAsync("/api/v1/elder/home")).StatusCode.Should().Be(HttpStatusCode.OK);
        (await phone.GetAsync("/api/v1/child/calls/contacts")).StatusCode.Should().Be(HttpStatusCode.OK);
    }

    [Fact]
    public async Task A_relation_is_the_adders_own()
    {
        var (owner, partner, familyId, ayten, _, _) = await SetUpAsync();
        var me = (await owner.GetFromJsonAsync<MeBody>("/api/v1/me"))!;
        ayten.RelationOf.Should().Be(me.Id, "\"Annem\" is the mother of the parent who added her");

        // The other parent renames her and keeps the relation: it stays the first parent's.
        var url = $"/api/v1/families/{familyId}/children/{ayten.Id}";
        var renamed = (await (await partner.PutAsJsonAsync(url, new { firstName = "Ayten Hanım", birthYear = 1948, color = ayten.Color, relation = "Mother" }))
            .Content.ReadFromJsonAsync<PersonBody>())!;
        renamed.RelationOf.Should().Be(me.Id);
    }

    [Fact]
    public async Task A_help_call_and_its_location_are_deleted_after_30_days()
    {
        var (owner, _, familyId, _, phone, _) = await SetUpAsync();
        var help = (await (await phone.PostAsJsonAsync("/api/v1/elder/help", new { latitude = 41.01, longitude = 28.97 })).Content.ReadFromJsonAsync<HelpBody>())!;
        api.Clock.Advance(TimeSpan.FromDays(31));
        try
        {
            using var scope = api.Services.CreateScope();
            await scope.ServiceProvider.GetRequiredService<Hally.Api.Features.Notifications.RetentionJob>().RunAsync(default);
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromDays(-31));
        }

        (await owner.GetAsync($"/api/v1/families/{familyId}/help-calls/{help.Id}")).StatusCode.Should().Be(HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task A_relative_shows_on_the_map_only_after_saying_yes_on_their_own_phone_and_can_stop()
    {
        var (owner, partner, familyId, ayten, phone, _) = await SetUpAsync();
        var f = $"/api/v1/families/{familyId}";
        async Task<ElderPinBody> Pin() => (await owner.GetFromJsonAsync<ElderMapBody>($"{f}/locations"))!.People.Single(p => p.Id == ayten.Id);

        (await Pin()).Should().Match<ElderPinBody>(p => p.Elder && !p.Sharing && p.Consent == null);
        (await phone.GetFromJsonAsync<ElderLocationBody>("/api/v1/child/location"))!.Should().Be(new ElderLocationBody(false, false, false, true));
        (await phone.PostAsJsonAsync("/api/v1/child/location/consent", new { share = false })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        // The family asks: nothing is shared until Ayten answers, and her reports are dropped.
        await owner.PutAsJsonAsync($"{f}/children/{ayten.Id}/location", new { enabled = true });
        (await Pin()).Should().Match<ElderPinBody>(p => !p.Sharing && p.Consent == "pending");
        (await phone.GetFromJsonAsync<ElderLocationBody>("/api/v1/child/location"))!.Should().Be(new ElderLocationBody(false, true, false, false));
        (await (await phone.PostAsJsonAsync("/api/v1/child/location", new { latitude = 41.01, longitude = 28.97 })).Content.ReadFromJsonAsync<ElderLocationBody>())!
            .Sharing.Should().BeFalse();
        (await Pin()).Latitude.Should().BeNull();

        // "Evet": she is on the map, and the parents hear about it.
        (await (await phone.PostAsJsonAsync("/api/v1/child/location/consent", new { share = true })).Content.ReadFromJsonAsync<ElderLocationBody>())!
            .Should().Be(new ElderLocationBody(true, false, true, false));
        await phone.PostAsJsonAsync("/api/v1/child/location", new { latitude = 41.01, longitude = 28.97 });
        (await Pin()).Should().Match<ElderPinBody>(p => p.Sharing && p.Consent == "yes" && p.Latitude == 41.01);
        (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().Contain(n => n.Title == "✅ Ayten konumunu ailesiyle paylaşıyor");
        (await partner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .Contain(n => n.Title == "✅ Ayten is sharing their location with the family");

        // Changing who sees her does not ask again.
        await owner.PutAsJsonAsync($"{f}/children/{ayten.Id}/location", new { enabled = true, visibleTo = Array.Empty<Guid>() });
        (await Pin()).Should().Match<ElderPinBody>(p => p.Sharing && p.Consent == "yes");

        // She stops it herself: the pin and its position are gone.
        (await (await phone.PostAsJsonAsync("/api/v1/child/location/consent", new { share = false })).Content.ReadFromJsonAsync<ElderLocationBody>())!
            .Should().Be(new ElderLocationBody(false, false, false, true));
        (await Pin()).Should().Match<ElderPinBody>(p => !p.Sharing && p.Consent == null && p.Latitude == null);

        // The family asks again and she says no: the map says so, and she can still start it herself later.
        await owner.PutAsJsonAsync($"{f}/children/{ayten.Id}/location", new { enabled = true });
        (await phone.GetFromJsonAsync<ElderLocationBody>("/api/v1/child/location"))!.Ask.Should().BeTrue();
        (await (await phone.PostAsJsonAsync("/api/v1/child/location/consent", new { share = false })).Content.ReadFromJsonAsync<ElderLocationBody>())!
            .Should().Be(new ElderLocationBody(false, false, false, true));
        (await Pin()).Consent.Should().Be("no");
        (await (await phone.PostAsJsonAsync("/api/v1/child/location/consent", new { share = true })).Content.ReadFromJsonAsync<ElderLocationBody>())!
            .Sharing.Should().BeTrue();
        (await Pin()).Should().Match<ElderPinBody>(p => p.Sharing && p.Consent == "yes");
    }

    [Fact]
    public async Task A_relative_can_start_sharing_their_location_without_being_asked_but_a_child_cannot()
    {
        var (owner, _, familyId, ayten, phone, _) = await SetUpAsync();
        var f = $"/api/v1/families/{familyId}";
        (await (await phone.PostAsJsonAsync("/api/v1/child/location/consent", new { share = true })).Content.ReadFromJsonAsync<ElderLocationBody>())!
            .Should().Be(new ElderLocationBody(true, false, true, false));
        await phone.PostAsJsonAsync("/api/v1/child/location", new { latitude = 41.02, longitude = 28.98 });
        var pin = (await owner.GetFromJsonAsync<ElderMapBody>($"{f}/locations"))!.People.Single(p => p.Id == ayten.Id);
        pin.Should().Match<ElderPinBody>(p => p.Sharing && p.Consent == "yes" && p.Latitude == 41.02);
        (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().Contain(n => n.Title == "✅ Ayten konumunu ailesiyle paylaşıyor");

        // A child's phone never decides this: the parents turn it on.
        var child = (await (await owner.PostIdempotentAsync($"{f}/children", new { firstName = "Deniz", birthYear = 2016 })).Content.ReadFromJsonAsync<PersonBody>())!;
        var code = (await (await owner.PostAsync($"{f}/children/{child.Id}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code })).Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        (await kid.GetFromJsonAsync<ElderLocationBody>("/api/v1/child/location"))!.CanStart.Should().BeFalse();
        (await kid.PostAsJsonAsync("/api/v1/child/location/consent", new { share = true })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }
}
