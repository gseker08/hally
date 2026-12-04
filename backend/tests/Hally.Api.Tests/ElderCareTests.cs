using System.Net;
using System.Net.Http.Json;
using FluentAssertions;

namespace Hally.Api.Tests;

public record PersonBody(Guid Id, string FirstName, int? BirthYear, string Color, string Kind, string? Relation, Guid? RelationOf = null);
public record CareFamilyBody(Guid Id, List<PersonBody> Children, bool CaresForChildren, bool CaresForElders);

[Collection(ApiCollection.Name)]
public class ElderCareTests(HallyApiFactory api)
{
    private async Task<(HttpClient Client, Guid FamilyId)> Family()
    {
        var client = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await client.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        return (client, family.Id);
    }

    private static Task<HttpResponseMessage> AddElder(HttpClient c, Guid familyId, string name = "Ayten", bool consent = true, int? birthYear = 1948) =>
        c.PostIdempotentAsync($"/api/v1/families/{familyId}/children",
            new { firstName = name, birthYear, kind = "Elder", relation = "Mother", consent });

    [Fact]
    public async Task A_relative_is_added_with_relation_and_consent_next_to_the_children()
    {
        var (c, familyId) = await Family();
        (await c.GetFromJsonAsync<CareFamilyBody>($"/api/v1/families/{familyId}"))!.Should()
            .Match<CareFamilyBody>(f => f.CaresForChildren && !f.CaresForElders, "an existing family keeps looking after children only");

        (await AddElder(c, familyId, consent: false)).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "KVKK: the relative must have agreed");
        (await c.PostIdempotentAsync($"/api/v1/families/{familyId}/children", new { firstName = "Ela", birthYear = 1948 }))
            .StatusCode.Should().Be(HttpStatusCode.BadRequest, "a child cannot be born in 1948");

        var res = await AddElder(c, familyId);
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var ayten = (await res.Content.ReadFromJsonAsync<PersonBody>())!;
        ayten.Should().Match<PersonBody>(p => p.Kind == "Elder" && p.Relation == "Mother" && p.BirthYear == 1948);
        var ela = (await (await c.PostIdempotentAsync($"/api/v1/families/{familyId}/children", new { firstName = "Ela", birthYear = 2018 }))
            .Content.ReadFromJsonAsync<PersonBody>())!;
        ela.Kind.Should().Be("Child");
        ela.Relation.Should().BeNull();

        var updated = await (await c.PutAsJsonAsync($"/api/v1/families/{familyId}/children/{ayten.Id}",
            new { firstName = "Ayten", birthYear = 1947, color = ayten.Color, relation = "MotherInLaw" })).Content.ReadFromJsonAsync<PersonBody>();
        updated!.Relation.Should().Be("MotherInLaw");

        var set = await c.PutAsJsonAsync($"/api/v1/families/{familyId}/care-for", new { children = true, elders = true });
        set.StatusCode.Should().Be(HttpStatusCode.OK);
        var family = (await set.Content.ReadFromJsonAsync<CareFamilyBody>())!;
        family.CaresForElders.Should().BeTrue();
        family.Children.Select(p => p.Kind).Should().Equal("Elder", "Child");
        (await c.PutAsJsonAsync($"/api/v1/families/{familyId}/care-for", new { children = false, elders = false }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
    }

    [Fact]
    public async Task Relatives_have_their_own_limit_and_pair_in_kolay_mod()
    {
        var (c, familyId) = await Family();
        Guid first = default;
        for (var i = 0; i < 4; i++)
        {
            var p = (await (await AddElder(c, familyId, $"Kişi {i}")).Content.ReadFromJsonAsync<PersonBody>())!;
            if (i == 0)
            {
                first = p.Id;
            }
        }

        (await AddElder(c, familyId, "Beşinci")).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await c.PostIdempotentAsync($"/api/v1/families/{familyId}/children", new { firstName = "Ela" }))
            .StatusCode.Should().Be(HttpStatusCode.Created, "children are counted separately");

        // A relative's phone pairs too, but opens Kolay mod (no lock): see EasyModeTests.
        (await c.PostAsync($"/api/v1/families/{familyId}/children/{first}/pairing-code", null)).StatusCode.Should().Be(HttpStatusCode.OK);

        // Shared processes work as they do for a child.
        (await c.PostIdempotentAsync($"/api/v1/families/{familyId}/medications",
            new { childId = first, name = "Beloc", dose = "50 mg", minIntervalMinutes = 720 })).StatusCode.Should().Be(HttpStatusCode.Created);
    }
}
