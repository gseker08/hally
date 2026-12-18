using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Location;
using Hally.Api.Features.Notifications;
using Hally.Domain.Location;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record LocationPersonBody(Guid Id, string Kind, string Name, string? Role, bool Me, bool Sharing, DateTimeOffset? Until, double? Latitude, double? Longitude,
    double? AccuracyMeters, int? BatteryPercent, DateTimeOffset? PositionAt, Guid? PlaceId, DateTimeOffset? PlaceSince, List<Guid>? VisibleTo);
public record PlaceBody(Guid Id, string Name, string Emoji, double Latitude, double Longitude, int RadiusMeters, List<Guid> WatchIds, bool NotifyArrive, bool NotifyLeave);
public record FamilyLocationsBody(List<LocationPersonBody> People, List<PlaceBody> Places);
public record ChildPlaceBody(Guid Id, string Name, string Emoji, bool Here, bool Alerts);
public record ChildLocationBody(bool Sharing, List<ChildPlaceBody> Places);
public record PositionResultBody(bool Sharing);

[Collection(ApiCollection.Name)]
public class LocationTests(HallyApiFactory api)
{
    // A school in Kadıköy and a point ~1 km away (home).
    private const double SchoolLat = 40.9900, SchoolLng = 29.0300;
    private const double HomeLat = 40.9990, HomeLng = 29.0300;

    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Ayse, HttpClient Mehmet, HttpClient Zeynep, Guid ZeynepId, string F, Guid ChildId, HttpClient Kid, string AyseToken, string MehmetToken)> FamilyAsync()
    {
        var ayse = await api.SignInAsync(Email(), "Ayşe Yılmaz");
        var family = (await (await ayse.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var invite = (await (await ayse.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var mehmet = await api.SignInAsync(Email(), "Mehmet");
        await mehmet.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var careInvite = (await (await ayse.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver" })).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var zeynep = await api.SignInAsync(Email(), "Zeynep");
        await zeynep.PostIdempotentAsync($"/api/v1/invitations/{careInvite.Token}/accept", null);
        var ayseToken = $"tok-{Guid.NewGuid():N}";
        var mehmetToken = $"tok-{Guid.NewGuid():N}";
        await ayse.PutAsJsonAsync("/api/v1/me/devices", new { platform = "android", token = ayseToken });
        await mehmet.PutAsJsonAsync("/api/v1/me/devices", new { platform = "android", token = mehmetToken });

        var child = (await (await ayse.PostIdempotentAsync($"{f}/children", new { firstName = "Deniz" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var code = (await (await ayse.PostAsync($"{f}/children/{child.Id}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code })).Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);

        var map = (await ayse.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!;
        var zeynepId = map.People.Single(p => p.Name == "Zeynep").Id;
        return (ayse, mehmet, zeynep, zeynepId, f, child.Id, kid, ayseToken, mehmetToken);
    }

    [Fact]
    public async Task Adults_share_their_own_location_and_choose_which_caregivers_see_it()
    {
        var (ayse, mehmet, zeynep, zeynepId, f, _, _, _, _) = await FamilyAsync();

        // Nobody shares yet: everyone is grey, no positions.
        var map = (await mehmet.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!;
        map.People.Select(p => p.Name).Should().Equal("Ayşe Yılmaz", "Mehmet", "Zeynep", "Deniz");
        map.People.Should().AllSatisfy(p => p.Sharing.Should().BeFalse());

        // Reporting without sharing is ignored.
        (await (await ayse.PostAsJsonAsync($"{f}/locations/me/position", new { latitude = HomeLat, longitude = HomeLng })).Content.ReadFromJsonAsync<PositionResultBody>())!
            .Sharing.Should().BeFalse();

        (await ayse.PutAsJsonAsync($"{f}/locations/me", new { enabled = true, duration = "Always" })).EnsureSuccessStatusCode();
        (await (await ayse.PostAsJsonAsync($"{f}/locations/me/position", new { latitude = HomeLat, longitude = HomeLng, accuracyMeters = 12.3, batteryPercent = 81 }))
            .Content.ReadFromJsonAsync<PositionResultBody>())!.Sharing.Should().BeTrue();

        var seen = (await mehmet.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!.People.Single(p => p.Name == "Ayşe Yılmaz");
        seen.Should().Match<LocationPersonBody>(p => p.Sharing && p.Latitude == HomeLat && p.BatteryPercent == 81 && p.Until == null && p.AccuracyMeters == 12.3);

        // The caregiver sees only herself until Ayşe lets her.
        (await zeynep.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!.People.Select(p => p.Name).Should().Equal("Zeynep");
        var mine = (await (await ayse.PutAsJsonAsync($"{f}/locations/me", new { enabled = true, duration = "Always", visibleTo = new[] { zeynepId, Guid.NewGuid() } }))
            .Content.ReadFromJsonAsync<FamilyLocationsBody>())!.People.Single(p => p.Me);
        mine.VisibleTo.Should().Equal(zeynepId);
        var forZeynep = (await zeynep.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!.People;
        forZeynep.Select(p => p.Name).Should().Equal("Ayşe Yılmaz", "Zeynep");
        forZeynep[0].VisibleTo.Should().BeNull("only parents and the person see who else may look");

        // Turning it off forgets the position.
        await ayse.PutAsJsonAsync($"{f}/locations/me", new { enabled = false });
        seen = (await mehmet.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!.People.Single(p => p.Name == "Ayşe Yılmaz");
        seen.Sharing.Should().BeFalse();
        seen.Latitude.Should().BeNull();
        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        (await db.LocationShares.SingleAsync(s => s.SubjectId == seen.Id)).Latitude.Should().BeNull();
    }

    [Fact]
    public async Task A_one_hour_share_runs_out_and_is_forgotten()
    {
        var (ayse, mehmet, _, _, f, _, _, _, _) = await FamilyAsync();
        var me = (await (await ayse.PutAsJsonAsync($"{f}/locations/me", new { enabled = true, duration = "Hour" })).Content.ReadFromJsonAsync<FamilyLocationsBody>())!
            .People.Single(p => p.Me);
        me.Until.Should().BeCloseTo(api.Clock.GetUtcNow().AddHours(1), TimeSpan.FromSeconds(5));
        await ayse.PostAsJsonAsync($"{f}/locations/me/position", new { latitude = HomeLat, longitude = HomeLng });

        api.Clock.Advance(TimeSpan.FromMinutes(61));
        try
        {
            (await mehmet.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!.People.Single(p => p.Id == me.Id)
                .Should().Match<LocationPersonBody>(p => !p.Sharing && p.Latitude == null);
            using var scope = api.Services.CreateScope();
            (await scope.ServiceProvider.GetRequiredService<LocationService>().ExpireAsync(CancellationToken.None)).Should().BeGreaterThan(0);
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            var share = await db.LocationShares.AsNoTracking().SingleAsync(s => s.SubjectId == me.Id);
            share.Enabled.Should().BeFalse();
            share.Latitude.Should().BeNull();
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromMinutes(-61));
        }
    }

    [Fact]
    public async Task Parents_turn_on_a_childs_sharing_and_hear_when_the_child_arrives_and_leaves()
    {
        var (ayse, mehmet, zeynep, zeynepId, f, childId, kid, ayseToken, mehmetToken) = await FamilyAsync();

        // Caregivers can't add places or turn on a child's sharing.
        (await zeynep.PostAsJsonAsync($"{f}/places", new { name = "Okul", latitude = SchoolLat, longitude = SchoolLng, radiusMeters = 200 })).StatusCode
            .Should().Be(HttpStatusCode.Forbidden);
        (await zeynep.PutAsJsonAsync($"{f}/children/{childId}/location", new { enabled = true })).StatusCode.Should().Be(HttpStatusCode.Forbidden);

        var school = (await (await ayse.PostAsJsonAsync($"{f}/places", new
        {
            name = "Okul",
            emoji = "🏫",
            latitude = SchoolLat,
            longitude = SchoolLng,
            radiusMeters = 200,
            watchIds = new[] { childId },
            notifyArrive = true,
            notifyLeave = true,
        })).Content.ReadFromJsonAsync<PlaceBody>())!;
        // The caregiver sees the place on the map, not which children it alerts about.
        (await zeynep.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!.Places.Should().ContainSingle(p => p.Name == "Okul" && p.WatchIds.Count == 0 && !p.NotifyArrive);
        (await ayse.PostAsJsonAsync($"{f}/places", new { name = "x", latitude = 0, longitude = 0, radiusMeters = 10 })).StatusCode
            .Should().Be(HttpStatusCode.UnprocessableEntity);

        // Off: the phone's reports are dropped and it shows nothing.
        (await (await kid.PostAsJsonAsync("/api/v1/child/location", new { latitude = SchoolLat, longitude = SchoolLng })).Content.ReadFromJsonAsync<ChildLocationBody>())!
            .Sharing.Should().BeFalse();

        await ayse.PutAsJsonAsync($"{f}/children/{childId}/location", new { enabled = true });
        var view = (await kid.GetFromJsonAsync<ChildLocationBody>("/api/v1/child/location"))!;
        view.Sharing.Should().BeTrue();
        view.Places.Should().ContainSingle(p => p.Name == "Okul" && !p.Here && p.Alerts);

        // At home, then at school: one arrival alert to both parents, none to the caregiver.
        await kid.PostAsJsonAsync("/api/v1/child/location", new { latitude = HomeLat, longitude = HomeLng, accuracyMeters = 20, batteryPercent = 64 });
        var before = api.Push.Sent.Count;
        view = (await (await kid.PostAsJsonAsync("/api/v1/child/location", new { latitude = SchoolLat + 0.0005, longitude = SchoolLng, accuracyMeters = 20 }))
            .Content.ReadFromJsonAsync<ChildLocationBody>())!;
        view.Places.Single().Here.Should().BeTrue();
        var pushes = api.Push.Sent.Skip(before).ToList();
        pushes.Select(p => p.Token).Should().BeEquivalentTo([ayseToken, mehmetToken]);
        pushes[0].Message.Title.Should().Be("🏫 Okul: Deniz vardı");

        var deniz = (await mehmet.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!.People.Single(p => p.Id == childId);
        deniz.Should().Match<LocationPersonBody>(p => p.Sharing && p.PlaceId == school.Id && p.PlaceSince != null && p.BatteryPercent == 64);
        (await zeynep.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!.People.Should().NotContain(p => p.Id == childId);

        // Wobbling just outside the circle doesn't flap; an inaccurate fix never alerts.
        before = api.Push.Sent.Count;
        await kid.PostAsJsonAsync("/api/v1/child/location", new { latitude = SchoolLat + 0.0020, longitude = SchoolLng, accuracyMeters = 20 }); // ~222 m
        await kid.PostAsJsonAsync("/api/v1/child/location", new { latitude = HomeLat, longitude = HomeLng, accuracyMeters = 900 });
        api.Push.Sent.Count.Should().Be(before);

        // Ayşe lets the caregiver see Deniz; now leaving reaches her too.
        await ayse.PutAsJsonAsync($"{f}/children/{childId}/location", new { enabled = true, visibleTo = new[] { zeynepId } });
        var zeynepToken = $"tok-{Guid.NewGuid():N}";
        await zeynep.PutAsJsonAsync("/api/v1/me/devices", new { platform = "android", token = zeynepToken });
        await kid.PostAsJsonAsync("/api/v1/child/location", new { latitude = HomeLat, longitude = HomeLng, accuracyMeters = 20 });
        pushes = api.Push.Sent.Skip(before).ToList();
        pushes.Select(p => p.Token).Should().BeEquivalentTo([ayseToken, mehmetToken, zeynepToken]);
        pushes.Should().AllSatisfy(p => p.Message.Title.Should().Be("🏫 Okul: Deniz ayrıldı"));
        (await zeynep.GetFromJsonAsync<FamilyLocationsBody>($"{f}/locations"))!.People.Should().Contain(p => p.Id == childId && p.Latitude == HomeLat);

        // Visits are kept 30 days.
        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        (await db.PlaceVisits.CountAsync(v => v.SubjectId == childId)).Should().Be(2);
        api.Clock.Advance(TimeSpan.FromDays(31));
        try
        {
            await scope.ServiceProvider.GetRequiredService<RetentionJob>().RunAsync(CancellationToken.None);
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromDays(-31));
        }

        (await db.PlaceVisits.CountAsync(v => v.SubjectId == childId)).Should().Be(0);

        // Deleting the place clears "here".
        (await ayse.DeleteAsync($"{f}/places/{school.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await kid.GetFromJsonAsync<ChildLocationBody>("/api/v1/child/location"))!.Places.Should().BeEmpty();
    }

    [Fact]
    public void Leaving_needs_the_margin_and_overlapping_places_switch_cleanly()
    {
        var now = DateTimeOffset.UtcNow;
        var a = new Place(Guid.NewGuid(), Guid.NewGuid(), now);
        a.Update("A", null, SchoolLat, SchoolLng, 200, [], true, true);
        var b = new Place(a.FamilyId, Guid.NewGuid(), now);
        b.Update("B", null, HomeLat, HomeLng, 200, [], true, true);
        var share = new LocationShare(a.FamilyId, LocationSubject.Child, Guid.NewGuid(), now);
        share.Set(true, null, [], now);

        share.Report(SchoolLat, SchoolLng, 10, null, now, [a, b]).Should().ContainSingle(c => c.Kind == PlaceTransition.Arrived && c.Place == a);
        share.Report(SchoolLat + 0.0020, SchoolLng, 10, null, now.AddMinutes(1), [a, b]).Should().BeEmpty();
        share.Report(SchoolLat, SchoolLng, 10, null, now.AddSeconds(30), [a, b]).Should().BeEmpty("a late, older fix is ignored");
        var moved = share.Report(HomeLat, HomeLng, 10, null, now.AddMinutes(2), [a, b]);
        moved.Select(c => (c.Kind, c.Place.Name)).Should().Equal((PlaceTransition.Left, "A"), (PlaceTransition.Arrived, "B"));
        Geo.DistanceMeters(SchoolLat, SchoolLng, HomeLat, HomeLng).Should().BeApproximately(1000, 5);
    }
}
