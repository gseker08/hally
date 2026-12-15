using System.Net;
using System.Net.Http.Json;
using FluentAssertions;

namespace Hally.Api.Tests;

public record LookBody(string? Look);
public record LookMemberBody(Guid UserId, string DisplayName, string? Look);
public record LookChildBody(Guid Id, string FirstName, string? Look);
public record LookFamilyBody(Guid Id, List<LookMemberBody> Members, List<LookChildBody> Children);

[Collection(ApiCollection.Name)]
public class AvatarLookTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Parent, HttpClient Caregiver, Guid FamilyId, Guid ChildId)> FamilyAsync()
    {
        var parent = await api.SignInAsync(Email(), "Ayşe");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var child = (await (await parent.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = "Ela" }))
            .Content.ReadFromJsonAsync<LookChildBody>())!;
        var invite = (await (await parent.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", new { role = "caregiver" }))
            .Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var caregiver = await api.SignInAsync(Email(), "Zeynep");
        (await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        return (parent, caregiver, family.Id, child.Id);
    }

    [Fact]
    public async Task Every_adult_picks_their_own_drawn_look_and_the_family_sees_it()
    {
        var (parent, caregiver, familyId, _) = await FamilyAsync();
        var f = $"/api/v1/families/{familyId}";

        (await parent.GetFromJsonAsync<LookFamilyBody>(f))!.Members.Should().OnlyContain(m => m.Look == null);

        var mine = await parent.PutAsJsonAsync($"{f}/members/me/look", new { look = "womanBob:sage" });
        mine.StatusCode.Should().Be(HttpStatusCode.OK);
        (await mine.Content.ReadFromJsonAsync<LookBody>())!.Look.Should().Be("womanBob:sage");
        (await caregiver.PutAsJsonAsync($"{f}/members/me/look", new { look = " grandma:lavender " })).StatusCode.Should().Be(HttpStatusCode.OK);

        var seen = (await caregiver.GetFromJsonAsync<LookFamilyBody>(f))!.Members;
        seen.Single(m => m.DisplayName == "Ayşe").Look.Should().Be("womanBob:sage");
        seen.Single(m => m.DisplayName == "Zeynep").Look.Should().Be("grandma:lavender");

        // Back to the default drawing.
        (await (await parent.PutAsJsonAsync($"{f}/members/me/look", new { look = (string?)null })).Content.ReadFromJsonAsync<LookBody>())!
            .Look.Should().BeNull();
    }

    [Fact]
    public async Task Parents_pick_a_childs_look_caregivers_cannot_and_unknown_drawings_are_refused()
    {
        var (parent, caregiver, familyId, childId) = await FamilyAsync();
        var url = $"/api/v1/families/{familyId}/children/{childId}/look";

        var res = await parent.PutAsJsonAsync(url, new { look = "girl:peach" });
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        (await res.Content.ReadFromJsonAsync<LookChildBody>())!.Look.Should().Be("girl:peach");
        (await parent.GetFromJsonAsync<LookFamilyBody>($"/api/v1/families/{familyId}"))!.Children.Single().Look.Should().Be("girl:peach");

        (await caregiver.PutAsJsonAsync(url, new { look = "boy:mist" })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await parent.PutAsJsonAsync(url, new { look = "dragon:peach" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await parent.PutAsJsonAsync(url, new { look = "girl:red" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await parent.PutAsJsonAsync($"/api/v1/families/{familyId}/members/me/look", new { look = "girl" })).StatusCode
            .Should().Be(HttpStatusCode.UnprocessableEntity);
    }
}
