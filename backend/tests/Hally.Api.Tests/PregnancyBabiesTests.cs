using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Domain.Common;

namespace Hally.Api.Tests;

public record BabiesBody(Guid Id, string? Nickname, int BabyCount, List<string?> Nicknames, Guid? BornChildId, List<Guid>? BornChildIds);
public record BabyKickBody(Guid Id, int? Baby);
public record BornBody(List<ChildBody> Children);

/// <summary>Twins, triplets…: one pregnancy, a nickname per baby, kicks per baby and one child profile per baby.</summary>
[Collection(ApiCollection.Name)]
public class PregnancyBabiesTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Guler, HttpClient Mert, Guid MertId, string Url, DateOnly Today)> FamilyAsync()
    {
        var guler = await api.SignInAsync(Email(), "Güler");
        var family = (await (await guler.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = TestZones.Daytime(api.Clock) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var invite = (await (await guler.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var mert = await api.SignInAsync(Email(), "Mert");
        (await mert.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();
        var members = (await guler.GetFromJsonAsync<List<MemberBody>>($"{f}/members"))!;
        return (guler, mert, members.Single(m => m.DisplayName == "Mert").UserId, f, FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), family.TimeZoneId));
    }

    [Fact]
    public async Task Twins_get_a_nickname_each_and_the_count_can_change()
    {
        var (guler, _, _, url, today) = await FamilyAsync();
        (await guler.PostIdempotentAsync($"{url}/pregnancies", new { dueDate = today.AddDays(100), consent = true, babyCount = 7 }))
            .StatusCode.Should().Be(HttpStatusCode.BadRequest);

        var res = await guler.PostIdempotentAsync($"{url}/pregnancies",
            new { dueDate = today.AddDays(100), consent = true, babyCount = 2, nicknames = new[] { "Fıstık", "Badem" } });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var p = (await res.Content.ReadFromJsonAsync<BabiesBody>())!;
        p.BabyCount.Should().Be(2);
        p.Nicknames.Should().Equal("Fıstık", "Badem");
        p.Nickname.Should().Be("Fıstık");

        // Triplets found at the next scan: the third has no nickname yet.
        var up = (await (await guler.PutAsJsonAsync($"{url}/pregnancies/{p.Id}", new { nickname = "Fıstık", dueDate = today.AddDays(100), babyCount = 3 }))
            .Content.ReadFromJsonAsync<BabiesBody>())!;
        up.Nicknames.Should().Equal("Fıstık", "Badem", null);

        // An old app that only sends "nickname" renames the first baby and keeps the others.
        up = (await (await guler.PutAsJsonAsync($"{url}/pregnancies/{p.Id}", new { nickname = "Minik", dueDate = today.AddDays(100) }))
            .Content.ReadFromJsonAsync<BabiesBody>())!;
        up.Nicknames.Should().Equal("Minik", "Badem", null);

        (await guler.PutAsJsonAsync($"{url}/pregnancies/{p.Id}", new { dueDate = today.AddDays(100), babyCount = 1, nicknames = new[] { "A", "B" } }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "more names than babies");
    }

    [Fact]
    public async Task A_kick_can_name_the_baby_or_not()
    {
        var (guler, _, _, url, today) = await FamilyAsync();
        var p = (await (await guler.PostIdempotentAsync($"{url}/pregnancies",
            new { dueDate = today.AddDays(100), consent = true, babyCount = 2, nicknames = new[] { "Fıstık", "Badem" } })).Content.ReadFromJsonAsync<BabiesBody>())!;
        var kicks = $"{url}/pregnancies/{p.Id}/kicks";

        var a = (await (await guler.PostIdempotentAsync(kicks, new { baby = 1 })).Content.ReadFromJsonAsync<BabyKickBody>())!;
        a.Baby.Should().Be(1);
        var b = (await (await guler.PostIdempotentAsync(kicks, new { })).Content.ReadFromJsonAsync<BabyKickBody>())!;
        b.Baby.Should().BeNull("Bilmiyorum");
        (await guler.PostIdempotentAsync(kicks, new { baby = 2 })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        (await guler.GetFromJsonAsync<List<BabyKickBody>>(kicks))!.Select(k => k.Baby).Should().Equal(1, null);
    }

    [Fact]
    public async Task Born_twins_become_two_children()
    {
        var (guler, mert, mertId, url, today) = await FamilyAsync();
        var p = (await (await guler.PostIdempotentAsync($"{url}/pregnancies",
            new { dueDate = today.AddDays(10), consent = true, babyCount = 2, nicknames = new[] { "Fıstık", "Badem" } })).Content.ReadFromJsonAsync<BabiesBody>())!;
        (await guler.PutAsJsonAsync($"{url}/pregnancies/{p.Id}/sharing", new { viewers = new[] { new { userId = mertId, view = "Full" } }, showToChildren = false }))
            .EnsureSuccessStatusCode();

        var born = $"{url}/pregnancies/{p.Id}/born";
        (await mert.PostIdempotentAsync(born, new { bornOn = today, babies = new[] { new { firstName = "Ela" }, new { firstName = "Ece" }, new { firstName = "Eda" } } }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "more babies than expected");
        (await mert.PostIdempotentAsync(born, new { bornOn = today, babies = new[] { new { firstName = "Ela" }, new { firstName = "" } } }))
            .StatusCode.Should().Be(HttpStatusCode.BadRequest, "each baby needs a name");
        (await mert.PostIdempotentAsync(born, new { bornOn = today, babies = new object[] { new { firstName = "Ela", weightKg = 2.4m }, new { firstName = "Ece" } } }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "a weight needs the health consent");

        var res = await mert.PostIdempotentAsync(born,
            new { bornOn = today, healthConsent = true, babies = new object[] { new { firstName = "Ela", weightKg = 2.4m }, new { firstName = "Ece", weightKg = 2.2m } } });
        res.StatusCode.Should().Be(HttpStatusCode.Created, await res.Content.ReadAsStringAsync());
        var children = (await res.Content.ReadFromJsonAsync<BornBody>())!.Children;
        children.Select(c => c.FirstName).Should().Equal("Ela", "Ece");

        var archived = (await guler.GetFromJsonAsync<List<BabiesBody>>($"{url}/pregnancies?archived=true"))!.Single();
        archived.BornChildIds.Should().Equal(children.Select(c => c.Id));
        archived.BornChildId.Should().Be(children[0].Id);
    }
}
