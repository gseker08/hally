using System.Net;
using System.Net.Http.Json;
using FluentAssertions;

namespace Hally.Api.Tests;

public record MemberBody(Guid UserId, string DisplayName, string Role);
public record FamilyBody(Guid Id, string Name, string TimeZoneId, List<MemberBody> Members);
public record InvitationBody(Guid Id, string Token, string Url, string ShareText, string WhatsAppUrl, DateTimeOffset ExpiresAt);
public record MeBody(Guid Id, string Email, string DisplayName, string Locale, List<FamilySummaryBody> Families);
public record FamilySummaryBody(Guid Id, string Name, string Role);

[Collection(ApiCollection.Name)]
public class FamilyFlowTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    [Fact]
    public async Task Sprint1_demo_two_adults_sign_in_and_join_the_same_family()
    {
        var ayse = await api.SignInAsync(Email(), "Ayşe");
        var created = await ayse.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz Ailesi", timeZoneId = "Europe/Istanbul" });
        created.StatusCode.Should().Be(HttpStatusCode.Created);
        var family = (await created.Content.ReadFromJsonAsync<FamilyBody>())!;

        var inviteRes = await ayse.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null);
        inviteRes.StatusCode.Should().Be(HttpStatusCode.Created);
        var invite = (await inviteRes.Content.ReadFromJsonAsync<InvitationBody>())!;
        invite.Url.Should().StartWith("https://hally.test/i/");
        invite.ShareText.Should().Contain("Ayşe").And.Contain(invite.Url);
        invite.WhatsAppUrl.Should().StartWith("https://wa.me/?text=");

        var preview = await api.CreateClient().GetFromJsonAsync<Dictionary<string, object>>($"/api/v1/invitations/{invite.Token}");
        preview!["familyName"].ToString().Should().Be("Yılmaz Ailesi");
        preview["status"].ToString().Should().Be("pending");

        // The link itself opens a page in a browser (it used to be a JSON 404): who invites, "open in Hally", the code.
        var browser = api.CreateClient();
        browser.DefaultRequestHeaders.AcceptLanguage.ParseAdd("tr-TR");
        var page = await browser.GetAsync($"/i/{invite.Token}");
        page.StatusCode.Should().Be(HttpStatusCode.OK);
        page.Content.Headers.ContentType!.MediaType.Should().Be("text/html");
        var html = await page.Content.ReadAsStringAsync();
        html.Should().Contain("Ayşe seni").And.Contain("Yılmaz Ailesi").And.Contain($"hally://open/i/{invite.Token}").And.Contain(invite.Token)
            .And.Contain("Davet linkim var");
        page.Headers.GetValues("Content-Security-Policy").Single().Should().Contain("script-src 'sha256-");
        (await browser.GetAsync("/i/not-a-real-token")).StatusCode.Should().Be(HttpStatusCode.NotFound);

        var mehmet = await api.SignInAsync(Email(), "Mehmet");
        var accept = await mehmet.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        accept.StatusCode.Should().Be(HttpStatusCode.OK);
        (await browser.GetAsync($"/i/{invite.Token}")).StatusCode.Should().Be(HttpStatusCode.Gone, "a used invitation says so");

        var members = await mehmet.GetFromJsonAsync<List<MemberBody>>($"/api/v1/families/{family.Id}/members");
        members!.Select(m => (m.DisplayName, m.Role)).Should().Equal(("Ayşe", "Owner"), ("Mehmet", "Adult"));

        var me = await mehmet.GetFromJsonAsync<MeBody>("/api/v1/me");
        me!.Families.Should().ContainSingle(f => f.Id == family.Id && f.Role == "Adult");
    }

    [Fact]
    public async Task Family_data_is_isolated_from_non_members()
    {
        var owner = await api.SignInAsync(Email(), "Owner");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "A" })).Content.ReadFromJsonAsync<FamilyBody>())!;

        var stranger = await api.SignInAsync(Email(), "Stranger");
        (await stranger.GetAsync($"/api/v1/families/{family.Id}")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await stranger.GetAsync($"/api/v1/families/{family.Id}/members")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await stranger.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await stranger.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = "Elif" })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task A_parent_fixes_the_family_name_without_creating_a_second_family()
    {
        var owner = await api.SignInAsync(Email(), "Owner");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Yılmz", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;

        var res = await owner.PutAsJsonAsync($"/api/v1/families/{family.Id}", new { name = "  Yılmaz Ailesi ", timeZoneId = "Europe/Berlin" });
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        var updated = (await res.Content.ReadFromJsonAsync<FamilyBody>())!;
        (updated.Id, updated.Name, updated.TimeZoneId).Should().Be((family.Id, "Yılmaz Ailesi", "Europe/Berlin"));

        (await owner.PutAsJsonAsync($"/api/v1/families/{family.Id}", new { name = "" })).StatusCode.Should().Be(HttpStatusCode.BadRequest);
        (await owner.PutAsJsonAsync($"/api/v1/families/{family.Id}", new { name = "X", timeZoneId = "Mars/Base" }))
            .StatusCode.Should().Be(HttpStatusCode.BadRequest);

        var me = await owner.GetFromJsonAsync<MeBody>("/api/v1/me");
        me!.Families.Should().ContainSingle().Which.Name.Should().Be("Yılmaz Ailesi");

        var stranger = await api.SignInAsync(Email(), "Stranger");
        (await stranger.PutAsJsonAsync($"/api/v1/families/{family.Id}", new { name = "Hack" })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Anonymous_requests_are_rejected()
    {
        var client = api.CreateClient();
        (await client.GetAsync("/api/v1/me")).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
        (await client.PostIdempotentAsync("/api/v1/families", new { name = "X" })).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
    }

    [Fact]
    public async Task Same_idempotency_key_creates_one_family()
    {
        var user = await api.SignInAsync(Email(), "Idem");
        var key = Guid.NewGuid().ToString();
        var first = await user.PostIdempotentAsync("/api/v1/families", new { name = "Tek Aile" }, key);
        var second = await user.PostIdempotentAsync("/api/v1/families", new { name = "Tek Aile" }, key);

        first.StatusCode.Should().Be(HttpStatusCode.Created);
        second.StatusCode.Should().Be(HttpStatusCode.Created);
        second.Headers.GetValues("Idempotent-Replayed").Should().Contain("true");
        (await second.Content.ReadFromJsonAsync<FamilyBody>())!.Id
            .Should().Be((await first.Content.ReadFromJsonAsync<FamilyBody>())!.Id);

        var me = await user.GetFromJsonAsync<MeBody>("/api/v1/me");
        me!.Families.Should().ContainSingle();

        var reused = await user.PostIdempotentAsync("/api/v1/families", new { name = "Başka" }, key);
        reused.StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
    }

    [Fact]
    public async Task Missing_idempotency_key_is_rejected()
    {
        var user = await api.SignInAsync(Email(), "NoKey");
        var res = await user.PostAsJsonAsync("/api/v1/families", new { name = "Aile" });
        res.StatusCode.Should().Be(HttpStatusCode.BadRequest);
        res.Content.Headers.ContentType!.MediaType.Should().Be("application/problem+json");
    }

    [Theory]
    [InlineData("Mars/Olympus")]
    [InlineData("GMT+3")]
    [InlineData("")]
    public async Task Invalid_time_zone_returns_validation_problem(string tz)
    {
        var user = await api.SignInAsync(Email(), "Tz");
        var res = await user.PostIdempotentAsync("/api/v1/families", new { name = "Aile", timeZoneId = tz });
        res.StatusCode.Should().Be(HttpStatusCode.BadRequest);
        (await res.Content.ReadAsStringAsync()).Should().Contain("TimeZoneId");
    }

    [Fact]
    public async Task Expired_invitation_cannot_be_accepted()
    {
        var owner = await api.SignInAsync(Email(), "Owner");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "B" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;

        var late = await api.SignInAsync(Email(), "Late");
        api.Clock.Advance(TimeSpan.FromDays(8));
        try
        {
            var res = await late.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
            res.StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
            (await res.Content.ReadAsStringAsync()).Should().Contain("invitation.expired");
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromDays(-8));
        }
    }

    [Fact]
    public async Task Accepted_invitation_cannot_be_reused_by_a_third_adult()
    {
        var owner = await api.SignInAsync(Email(), "Owner");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "C" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;

        var partner = await api.SignInAsync(Email(), "Partner");
        (await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);

        var third = await api.SignInAsync(Email(), "Third");
        var res = await third.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        res.StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await res.Content.ReadAsStringAsync()).Should().Contain("invitation.accepted");
    }

    [Fact]
    public async Task Unknown_invitation_returns_404()
    {
        var res = await api.CreateClient().GetAsync("/api/v1/invitations/not-a-real-token");
        res.StatusCode.Should().Be(HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task Child_is_added_with_first_name_only()
    {
        var owner = await api.SignInAsync(Email(), "Owner");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "D" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var res = await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = "Elif", birthYear = 2018 });
        res.StatusCode.Should().Be(HttpStatusCode.Created);

        var full = await owner.GetFromJsonAsync<Dictionary<string, object>>($"/api/v1/families/{family.Id}");
        full!["children"].ToString().Should().Contain("Elif");
    }
}
