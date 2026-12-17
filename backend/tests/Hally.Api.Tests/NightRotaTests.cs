using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.NightRota;
using Hally.Domain.Feeding;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record NightPersonBody(Guid UserId, string Name);
public record NightBody(DateOnly Night, Guid? UserId, string? Name, bool Swapped);
public record NightWakesBody(Guid UserId, string Name, int Count);
public record NightRotaBody(string Mode, List<Guid> Order, DateOnly StartsOn, List<Guid?> ByDay, string RemindAt, NightBody Tonight, List<NightBody> Nights,
    List<NightWakesBody> Wakes, List<NightPersonBody> People, bool CanEdit);

/// <summary>"Gece sırası". The test clock starts at noon in Istanbul.</summary>
[Collection(ApiCollection.Name)]
public class NightRotaTests(HallyApiFactory api)
{
    private sealed record Family(HttpClient Guler, Guid GulerId, HttpClient Mert, Guid MertId, HttpClient Zeynep, Guid ZeynepId, Guid FamilyId, string Url);

    private async Task<Family> FamilyAsync()
    {
        var guler = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await guler.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await guler.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var mert = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Mert");
        await mert.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var care = (await (await guler.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", new { role = "caregiver" }))
            .Content.ReadFromJsonAsync<InvitationBody>())!;
        var zeynep = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Zeynep");
        (await zeynep.PostIdempotentAsync($"/api/v1/invitations/{care.Token}/accept", null)).EnsureSuccessStatusCode();
        var f = (await guler.GetFromJsonAsync<FamilyBody>($"/api/v1/families/{family.Id}"))!;
        Guid Id(string name) => f.Members.Single(m => m.DisplayName == name).UserId;
        return new Family(guler, Id("Güler"), mert, Id("Mert"), zeynep, Id("Zeynep"), family.Id, $"/api/v1/families/{family.Id}/night-rota");
    }

    private async Task<int> RunJob()
    {
        using var scope = api.Services.CreateScope();
        return await scope.ServiceProvider.GetRequiredService<NightRotaJob>().RunAsync(default);
    }

    [Fact]
    public void Rotating_takes_turns_by_night_and_by_day_uses_the_weekday()
    {
        var a = Guid.NewGuid();
        var b = Guid.NewGuid();
        var rota = new NightRota(Guid.NewGuid(), DateTimeOffset.UtcNow);
        var start = new DateOnly(2027, 5, 3); // a Monday
        rota.Set(NightRotaMode.Rotating, [a, b], start, [], new TimeOnly(22, 0), DateTimeOffset.UtcNow);
        rota.On(start).Should().Be(a);
        rota.On(start.AddDays(1)).Should().Be(b);
        rota.On(start.AddDays(2)).Should().Be(a);
        rota.On(start.AddDays(-1)).Should().Be(b);

        rota.Set(NightRotaMode.ByDay, [], start, [b, null, a, null, null, null, a], new TimeOnly(22, 0), DateTimeOffset.UtcNow);
        rota.On(start).Should().Be(b);
        rota.On(start.AddDays(1)).Should().BeNull();
        rota.On(start.AddDays(6)).Should().Be(a, "Sunday");

        NightRota.NightOf(new DateTime(2027, 5, 4, 3, 0, 0)).Should().Be(new DateOnly(2027, 5, 3), "3 am is still Monday night");
        NightRota.NightOf(new DateTime(2027, 5, 4, 21, 0, 0)).Should().Be(new DateOnly(2027, 5, 4));
        FluentActions.Invoking(() => rota.Set(NightRotaMode.Rotating, [a], start, [], new TimeOnly(22, 0), DateTimeOffset.UtcNow))
            .Should().Throw<Hally.Domain.Common.DomainException>();
    }

    [Fact]
    public async Task Parents_set_the_rota_and_hand_a_night_over_the_caregiver_sees_only_her_nights()
    {
        var x = await FamilyAsync();
        (await x.Guler.GetFromJsonAsync<NightRotaBody>(x.Url))!.Mode.Should().Be("Off");

        var res = await x.Guler.PutAsJsonAsync(x.Url, new { mode = "Rotating", order = new[] { x.MertId, x.GulerId, x.ZeynepId } });
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        var rota = (await res.Content.ReadFromJsonAsync<NightRotaBody>())!;
        rota.Tonight.Name.Should().Be("Mert");
        rota.Nights.Select(n => n.Name).Should().Equal("Mert", "Güler", "Zeynep", "Mert", "Güler", "Zeynep", "Mert");
        rota.People.Should().HaveCount(3);

        (await x.Zeynep.PutAsJsonAsync(x.Url, new { mode = "Off" })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        var hers = (await x.Zeynep.GetFromJsonAsync<NightRotaBody>(x.Url))!;
        hers.Nights.Should().OnlyContain(n => n.UserId == x.ZeynepId).And.HaveCount(2);
        hers.Tonight.UserId.Should().BeNull("tonight is not hers");
        hers.People.Should().BeEmpty();
        hers.CanEdit.Should().BeFalse();

        // Zeynep cannot hand over Mert's night; Mert can.
        (await x.Zeynep.PostAsJsonAsync($"{x.Url}/swaps", new { night = rota.Tonight.Night, userId = x.ZeynepId })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        var swapped = (await (await x.Mert.PostAsJsonAsync($"{x.Url}/swaps", new { night = rota.Tonight.Night, userId = x.GulerId }))
            .Content.ReadFromJsonAsync<NightRotaBody>())!;
        swapped.Tonight.Name.Should().Be("Güler");
        swapped.Tonight.Swapped.Should().BeTrue();
        (await x.Guler.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .ContainSingle(n => n.Kind == "NightSwap").Which.Title.Should().Be("Mert geceyi sana devretti: bu gece");

        (await x.Guler.PutAsJsonAsync(x.Url, new { mode = "Rotating", order = new[] { x.MertId, Guid.NewGuid() } }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "only family members");
        (await x.Guler.PutAsJsonAsync(x.Url, new { mode = "Rotating", order = new[] { x.MertId } })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
    }

    [Fact]
    public async Task Tonights_person_is_reminded_once_in_the_evening_and_night_wakes_are_counted()
    {
        var x = await FamilyAsync();
        await x.Guler.PutAsJsonAsync(x.Url, new { mode = "Rotating", order = new[] { x.MertId, x.GulerId }, remindAt = "13:00" });
        (await RunJob()).Should().Be(0, "it is noon, before the reminder time");

        api.Clock.Advance(TimeSpan.FromHours(1.5));
        try
        {
            (await RunJob()).Should().BeGreaterThanOrEqualTo(1);
            (await RunJob()).Should().Be(0, "once a night");
            (await x.Mert.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
                .ContainSingle(n => n.Kind == "NightTurn").Which.Title.Should().Be("Bu gece sıra sende");
            (await x.Guler.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().NotContain(n => n.Kind == "NightTurn");
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromHours(-1.5));
        }

        var child = (await (await x.Guler.PostIdempotentAsync($"/api/v1/families/{x.FamilyId}/children", new { firstName = "Can" })).Content.ReadFromJsonAsync<ChildBody>())!;
        // Noon in Istanbul: 9 hours ago was 03:00, a night wake; 2 hours ago was 10:00, not one.
        var now = api.Clock.GetUtcNow();
        await x.Guler.PostAsJsonAsync($"/api/v1/families/{x.FamilyId}/children/{child.Id}/feeding", new { kind = "Breast", side = "Left", at = now.AddHours(-9) });
        await x.Guler.PostAsJsonAsync($"/api/v1/families/{x.FamilyId}/children/{child.Id}/diapers", new { kind = "Wet", at = now.AddHours(-8.5) });
        await x.Mert.PostAsJsonAsync($"/api/v1/families/{x.FamilyId}/children/{child.Id}/diapers", new { kind = "Wet", at = now.AddHours(-2) });
        var wakes = (await x.Guler.GetFromJsonAsync<NightRotaBody>(x.Url))!.Wakes;
        wakes.Should().ContainSingle().Which.Should().Be(new NightWakesBody(x.GulerId, "Güler", 2));
    }
}
