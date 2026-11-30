using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Rides;
using Hally.Domain.Common;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record RideHolderBody(Guid UserId, string Name, bool Caregiver);
public record RideSlotBody(Guid EventId, string Title, DateTimeOffset StartsAt, List<Guid> ChildIds, DateOnly Day, RideHolderBody? DropOff, RideHolderBody? PickUp);

[Collection(ApiCollection.Name)]
public class RideTests(HallyApiFactory api)
{
    /// <summary>A zone where it is 20:00-20:59 right now, so tomorrow's alert is due.</summary>
    private string EveningZone()
    {
        var offset = 20 - api.Clock.GetUtcNow().UtcDateTime.Hour;
        if (offset < -12)
        {
            offset += 24;
        }

        if (offset > 14)
        {
            offset -= 24;
        }

        return offset == 0 ? "Etc/UTC" : $"Etc/GMT{(offset > 0 ? "-" : "+")}{Math.Abs(offset)}";
    }

    private record Fam(HttpClient Parent, HttpClient Partner, Guid PartnerId, string F, Guid FamilyId, Guid ChildId, string Zone, DateOnly Tomorrow);

    private async Task<Fam> FamilyAsync(string? zone = null)
    {
        zone ??= TestZones.Daytime(api.Clock);
        var parent = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = zone })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var child = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var partner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Mehmet");
        (await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();
        var partnerId = (await partner.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        return new Fam(parent, partner, partnerId, f, family.Id, child.Id, zone, FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), zone).AddDays(1));
    }

    private static async Task<Guid> EventAsync(Fam fam, string title, DateOnly day, double hour, Guid[]? children = null, bool allDay = false, string repeat = "None")
    {
        var start = FamilyTimeZone.StartOfDay(day, fam.Zone).AddHours(hour);
        var res = await fam.Parent.PostIdempotentAsync($"{fam.F}/events",
            new { title, startsAt = start, endsAt = start.AddHours(1), allDay, childIds = children ?? [fam.ChildId], repeat });
        res.EnsureSuccessStatusCode();
        return (await res.Content.ReadFromJsonAsync<SavedEventBody>())!.Event.Id;
    }

    [Fact]
    public async Task Timed_child_events_have_two_open_legs_and_anyone_can_take_one()
    {
        var fam = await FamilyAsync();
        var swim = await EventAsync(fam, "Yüzme dersi", fam.Tomorrow, 9.5);
        await EventAsync(fam, "Veli toplantısı", fam.Tomorrow, 18, children: []);
        await EventAsync(fam, "Okul gezisi", fam.Tomorrow, 0, allDay: true);

        var slots = await fam.Parent.GetFromJsonAsync<List<RideSlotBody>>($"{fam.F}/rides?from={fam.Tomorrow:yyyy-MM-dd}");
        slots!.Should().ContainSingle(s => s.EventId == swim).Which.DropOff.Should().BeNull("only timed events tagged with a child need rides");

        var taken = await fam.Partner.PutAsJsonAsync($"{fam.F}/events/{swim}/rides/{fam.Tomorrow:yyyy-MM-dd}/PickUp", new { });
        taken.StatusCode.Should().Be(HttpStatusCode.OK);
        var slot = (await taken.Content.ReadFromJsonAsync<RideSlotBody>())!;
        slot.PickUp!.Name.Should().Be("Mehmet");
        slot.DropOff.Should().BeNull();

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var note = await db.Notifications.SingleAsync(n => n.FamilyId == fam.FamilyId && n.Kind == NotificationKind.RideClaimed);
        note.Title.Should().Be("🏠 Mehmet getirecek", "the other parent hears who took it");

        (await fam.Parent.PutAsJsonAsync($"{fam.F}/rides-off", new { off = true })).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await fam.Parent.PutAsJsonAsync($"{fam.F}/events/{swim}/rides-off", new { off = true })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await fam.Parent.GetFromJsonAsync<List<RideSlotBody>>($"{fam.F}/rides?from={fam.Tomorrow:yyyy-MM-dd}"))!.Should().BeEmpty("Ulaşım gerekmiyor");
    }

    [Fact]
    public async Task A_weekly_event_keeps_a_separate_driver_for_each_week()
    {
        var fam = await FamilyAsync();
        var swim = await EventAsync(fam, "Yüzme dersi", fam.Tomorrow, 9.5, repeat: "Weekly");
        var nextWeek = fam.Tomorrow.AddDays(7);
        await fam.Parent.PutAsJsonAsync($"{fam.F}/events/{swim}/rides/{fam.Tomorrow:yyyy-MM-dd}/DropOff", new { });
        await fam.Parent.PutAsJsonAsync($"{fam.F}/events/{swim}/rides/{nextWeek:yyyy-MM-dd}/DropOff", new { userId = fam.PartnerId });

        var slots = (await fam.Parent.GetFromJsonAsync<List<RideSlotBody>>($"{fam.F}/rides?from={fam.Tomorrow:yyyy-MM-dd}&to={nextWeek:yyyy-MM-dd}"))!;
        slots.Select(s => (s.Day, s.DropOff!.Name)).Should().Equal((fam.Tomorrow, "Güler"), (nextWeek, "Mehmet"));

        (await fam.Parent.PutAsJsonAsync($"{fam.F}/events/{swim}/rides/{fam.Tomorrow.AddDays(1):yyyy-MM-dd}/DropOff", new { }))
            .StatusCode.Should().Be(HttpStatusCode.NotFound, "no lesson that day");
        (await fam.Parent.DeleteAsync($"{fam.F}/events/{swim}/rides/{nextWeek:yyyy-MM-dd}/DropOff")).StatusCode.Should().Be(HttpStatusCode.NoContent);
    }

    [Fact]
    public async Task A_caregiver_can_take_a_ride_but_not_give_one_to_someone_else()
    {
        var fam = await FamilyAsync();
        var swim = await EventAsync(fam, "Yüzme dersi", fam.Tomorrow, 9.5);
        var invite = (await (await fam.Parent.PostIdempotentAsync($"{fam.F}/invitations", new { role = "caregiver" })).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var caregiver = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        (await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();

        (await caregiver.PutAsJsonAsync($"{fam.F}/events/{swim}/rides/{fam.Tomorrow:yyyy-MM-dd}/DropOff", new { userId = fam.PartnerId }))
            .StatusCode.Should().Be(HttpStatusCode.Forbidden);
        var mine = await caregiver.PutAsJsonAsync($"{fam.F}/events/{swim}/rides/{fam.Tomorrow:yyyy-MM-dd}/DropOff", new { });
        (await mine.Content.ReadFromJsonAsync<RideSlotBody>())!.DropOff.Should().Match<RideHolderBody>(h => h.Name == "Ayşe" && h.Caregiver);
        (await caregiver.PutAsJsonAsync($"{fam.F}/events/{swim}/rides-off", new { off = true })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task The_evening_before_parents_hear_about_open_legs_once_and_ben_alirim_takes_them()
    {
        var fam = await FamilyAsync(EveningZone());
        var swim = await EventAsync(fam, "Yüzme dersi", fam.Tomorrow, 9.5);
        var piano = await EventAsync(fam, "Piyano", fam.Tomorrow, 15);
        await fam.Partner.PutAsJsonAsync($"{fam.F}/events/{piano}/rides/{fam.Tomorrow:yyyy-MM-dd}/DropOff", new { });
        await fam.Partner.PutAsJsonAsync($"{fam.F}/events/{piano}/rides/{fam.Tomorrow:yyyy-MM-dd}/PickUp", new { });

        using var scope = api.Services.CreateScope();
        var job = scope.ServiceProvider.GetRequiredService<RideService>();
        (await job.AlertAsync(default)).Should().BeGreaterThanOrEqualTo(2);
        (await job.AlertAsync(default)).Should().Be(0, "once an evening");

        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var alerts = await db.Notifications.Where(n => n.FamilyId == fam.FamilyId && n.Kind == NotificationKind.RideMissing).ToListAsync();
        alerts.Should().HaveCount(2).And.OnlyContain(n => n.TargetId == swim);
        alerts[0].Title.Should().Be("🚗 Yüzme dersi, yarın 09:30: götüren ve getiren yok");
        alerts[0].Body.Should().Be("Ela için kim üstlenecek?");

        var claimed = await fam.Parent.PostAsJsonAsync($"{fam.F}/events/{swim}/rides/claim", new { });
        var slot = (await claimed.Content.ReadFromJsonAsync<RideSlotBody>())!;
        slot.DropOff!.Name.Should().Be("Güler");
        slot.PickUp!.Name.Should().Be("Güler");
    }
}
