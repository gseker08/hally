using System.Net;
using System.Net.Http.Json;
using FluentAssertions;

namespace Hally.Api.Tests;

public record MeasurementItemBody(Guid Id, string Kind, decimal Value, decimal? Value2, int? Pulse, string? Timing, DateTimeOffset MeasuredAt,
    string? RecordedByName, string? Note, bool OutOfRange);
public record RangeBody(string Kind, decimal? Min, decimal? Max, decimal? Min2, decimal? Max2);
public record MeasurementsBody(Guid ChildId, List<RangeBody> Ranges, List<MeasurementItemBody> Items);

[Collection(ApiCollection.Name)]
public class MeasurementTests(HallyApiFactory api)
{
    [Fact]
    public async Task Readings_outside_the_family_range_are_marked_and_tell_the_other_adults()
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var partner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Mert Yılmaz", "en");
        await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var ayten = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/children",
            new { firstName = "Ayten", birthYear = 1948, kind = "Elder", relation = "Mother", consent = true })).Content.ReadFromJsonAsync<PersonBody>())!;
        var url = $"/api/v1/families/{family.Id}/children/{ayten.Id}/measurements";

        // No range yet: Hally keeps the reading and says nothing about it.
        var first = await partner.PostIdempotentAsync(url, new { kind = "BloodPressure", value = 160, value2 = 95, pulse = 80 });
        first.StatusCode.Should().Be(HttpStatusCode.Created);
        (await first.Content.ReadFromJsonAsync<MeasurementItemBody>())!.OutOfRange.Should().BeFalse();

        (await owner.PostIdempotentAsync(url, new { kind = "BloodPressure", value = 80, value2 = 120 })).StatusCode
            .Should().Be(HttpStatusCode.UnprocessableEntity, "diastolic above systolic is a typo");
        (await owner.PostIdempotentAsync(url, new { kind = "Temperature", value = 52 })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await partner.PutAsJsonAsync($"{url}/ranges/BloodPressure", new { min = 100, max = 140 })).StatusCode
            .Should().Be(HttpStatusCode.OK, "any parent may enter the doctor's range");
        (await owner.PutAsJsonAsync($"{url}/ranges/BloodPressure", new { min = 140, max = 100 })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await owner.PutAsJsonAsync($"{url}/ranges/BloodPressure", new { min = 100, max = 140, max2 = 90 })).StatusCode.Should().Be(HttpStatusCode.OK);

        var high = (await (await owner.PostIdempotentAsync(url, new { kind = "BloodPressure", value = 152, value2 = 90, pulse = 76, note = "Baş ağrısı vardı" }))
            .Content.ReadFromJsonAsync<MeasurementItemBody>())!;
        high.OutOfRange.Should().BeTrue();
        var ok = (await (await owner.PostIdempotentAsync(url, new { kind = "BloodPressure", value = 128, value2 = 82, pulse = 72 }))
            .Content.ReadFromJsonAsync<MeasurementItemBody>())!;
        ok.OutOfRange.Should().BeFalse();
        (await owner.PostIdempotentAsync(url, new { kind = "Glucose", value = 110, timing = "Fasting" })).StatusCode.Should().Be(HttpStatusCode.Created);

        var inbox = (await partner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!;
        var alert = inbox.Items.Should().ContainSingle(n => n.Kind == "MeasurementAlert").Subject;
        alert.Title.Should().Be("Ayten · Blood pressure 152/90");
        alert.Body.Should().Be("Outside the range your family entered (100–140 / ≤ 90). Written by Güler.");
        alert.TargetId.Should().Be(ayten.Id);
        (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().NotContain(n => n.Kind == "MeasurementAlert",
            "the writer already knows");

        var list = (await owner.GetFromJsonAsync<MeasurementsBody>(url))!;
        list.Ranges.Should().ContainSingle().Which.Should().Be(new RangeBody("BloodPressure", 100, 140, null, 90));
        list.Items.Should().HaveCount(4);
        list.Items.Single(i => i.Kind == "Glucose").Timing.Should().Be("Fasting");
        list.Items.Single(i => i.Note == "Baş ağrısı vardı").RecordedByName.Should().Be("Güler");

        (await owner.DeleteAsync($"{url}/{high.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await owner.DeleteAsync($"{url}/ranges/BloodPressure")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        var after = (await owner.GetFromJsonAsync<MeasurementsBody>(url))!;
        after.Items.Should().HaveCount(3);
        after.Ranges.Should().BeEmpty();

        var stranger = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Yabancı");
        (await stranger.GetAsync(url)).StatusCode.Should().BeOneOf(HttpStatusCode.Forbidden, HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task Short_form_blood_pressure_is_read_as_mmHg()
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Kaya" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var dede = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/children",
            new { firstName = "Dede", birthYear = 1945, kind = "Elder", relation = "Father", consent = true })).Content.ReadFromJsonAsync<PersonBody>())!;
        var url = $"/api/v1/families/{family.Id}/children/{dede.Id}/measurements";

        // "12'ye 8" and "12,5'e 8", as people say it in Turkey.
        var short1 = (await (await owner.PostIdempotentAsync(url, new { kind = "BloodPressure", value = 12, value2 = 8, pulse = 99 }))
            .Content.ReadFromJsonAsync<MeasurementItemBody>())!;
        (short1.Value, short1.Value2).Should().Be((120m, 80m));
        var short2 = (await (await owner.PostIdempotentAsync(url, new { kind = "BloodPressure", value = 12.5m, value2 = 8 }))
            .Content.ReadFromJsonAsync<MeasurementItemBody>())!;
        (short2.Value, short2.Value2).Should().Be((125m, 80m));
        var mixed = (await (await owner.PostIdempotentAsync(url, new { kind = "BloodPressure", value = 130, value2 = 9 }))
            .Content.ReadFromJsonAsync<MeasurementItemBody>())!;
        (mixed.Value, mixed.Value2).Should().Be((130m, 90m));
        (await owner.PostIdempotentAsync(url, new { kind = "BloodPressure", value = 8, value2 = 12 })).StatusCode
            .Should().Be(HttpStatusCode.UnprocessableEntity);

        (await owner.PutAsJsonAsync($"{url}/ranges/BloodPressure", new { min = 10, max = 14, max2 = 9 })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await owner.GetFromJsonAsync<MeasurementsBody>(url))!.Ranges.Should().ContainSingle()
            .Which.Should().Be(new RangeBody("BloodPressure", 100, 140, null, 90));
    }
}
