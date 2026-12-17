using System.Net;
using System.Net.Http.Json;
using FluentAssertions;

namespace Hally.Api.Tests;

public record NameVoteBody(string Name, bool Liked);
public record NameAddedBody(string Name, bool Mine);
public record NamesBody(int Baby, List<NameVoteBody> Mine, List<NameAddedBody> Added, List<string> Matches, int Voters, string? Chosen);
public record ChosenPregnancyBody(Guid Id, string View, string? Nickname, List<string?>? ChosenNames);

/// <summary>"İsim bulalım": each person's swipes stay their own; the family sees only names two of them liked.</summary>
[Collection(ApiCollection.Name)]
public class PregnancyNameTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Guler, HttpClient Mert, Guid MertId, HttpClient Ayse, Guid AyseId, string F, string N)> FamilyAsync()
    {
        var guler = await api.SignInAsync(Email(), "Güler");
        var family = (await (await guler.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var mert = await api.SignInAsync(Email(), "Mert");
        var invite = (await (await guler.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        await mert.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var careInvite = (await (await guler.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver" })).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var ayse = await api.SignInAsync(Email(), "Ayşe");
        await ayse.PostIdempotentAsync($"/api/v1/invitations/{careInvite.Token}/accept", null);
        var members = (await guler.GetFromJsonAsync<List<MemberBody>>($"{f}/members"))!;
        var today = DateOnly.FromDateTime(api.Clock.GetUtcNow().UtcDateTime);
        var p = (await (await guler.PostIdempotentAsync($"{f}/pregnancies", new { nickname = "Fıstık", dueDate = today.AddDays(130), consent = true }))
            .Content.ReadFromJsonAsync<ClosedPregnancyBody>())!;
        return (guler, mert, members.Single(m => m.DisplayName == "Mert").UserId, ayse, members.Single(m => m.DisplayName == "Ayşe").UserId, f,
            $"{f}/pregnancies/{p.Id}");
    }

    private static async Task<NamesBody> VoteAsync(HttpClient who, string n, string name, bool liked, int baby = 0)
    {
        var res = await who.PostAsJsonAsync($"{n}/names/votes", new { baby, name, liked });
        res.EnsureSuccessStatusCode();
        return (await res.Content.ReadFromJsonAsync<NamesBody>())!;
    }

    [Fact]
    public async Task Swipes_stay_private_and_only_names_both_liked_become_matches()
    {
        var (guler, mert, mertId, _, _, _, n) = await FamilyAsync();
        (await mert.GetAsync($"{n}/names")).StatusCode.Should().Be(HttpStatusCode.NotFound, "not shared with him yet");

        await VoteAsync(guler, n, "Defne", true);
        await VoteAsync(guler, n, "Ela", false);
        var alone = await VoteAsync(guler, n, "  zümrüt  ", true);
        alone.Mine.Should().Equal(new NameVoteBody("Defne", true), new NameVoteBody("Ela", false), new NameVoteBody("Zümrüt", true));
        alone.Voters.Should().Be(1);
        alone.Matches.Should().BeEmpty("there is nobody to match with yet");

        (await guler.PutAsJsonAsync($"{n}/sharing", new { viewers = new[] { new { userId = mertId, view = "Full" } }, showToChildren = false }))
            .EnsureSuccessStatusCode();
        var his = (await mert.GetFromJsonAsync<NamesBody>($"{n}/names"))!;
        his.Mine.Should().BeEmpty("her swipes are hers");
        his.Voters.Should().Be(2);
        his.Matches.Should().BeEmpty();

        his = await VoteAsync(mert, n, "defne", true);
        his.Matches.Should().Equal("Defne");
        (await guler.GetFromJsonAsync<NamesBody>($"{n}/names"))!.Matches.Should().Equal("Defne");
        (await guler.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .ContainSingle(x => x.Kind == "PregnancyNameMatch").Which.Title.Should().Be("Bir isimde buluştunuz: Defne");

        (await VoteAsync(mert, n, "Ela", true)).Matches.Should().Equal(["Defne"], "she passed on Ela, and that stays between her and the app");
        (await VoteAsync(mert, n, "Defne", true)).Matches.Should().Equal("Defne");
        (await guler.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Count(x => x.Kind == "PregnancyNameMatch").Should().Be(1);

        var undone = (await (await guler.DeleteAsync($"{n}/names/votes?baby=0&name=Defne")).Content.ReadFromJsonAsync<NamesBody>())!;
        undone.Matches.Should().BeEmpty();
        undone.Mine.Select(v => v.Name).Should().Equal("Ela", "Zümrüt");

        (await guler.PostAsJsonAsync($"{n}/names/votes", new { baby = 0, name = "D3fne", liked = true })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await guler.PostAsJsonAsync($"{n}/names/votes", new { baby = 1, name = "Defne", liked = true })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        var mertExport = await mert.GetStringAsync("/api/v1/me/export");
        mertExport.Should().NotContain("Zümrüt", "her swipes are not in his export");
        var gulerExport = await guler.GetStringAsync("/api/v1/me/export");
        gulerExport.Should().Contain("Zümrüt");
    }

    [Fact]
    public async Task Added_names_join_both_decks_and_a_decided_name_can_stay_a_surprise()
    {
        var (guler, mert, mertId, ayse, ayseId, _, n) = await FamilyAsync();
        (await guler.PutAsJsonAsync($"{n}/sharing",
                new { viewers = new object[] { new { userId = mertId, view = "Full" }, new { userId = ayseId, view = "Countdown" } }, showToChildren = false }))
            .EnsureSuccessStatusCode();
        (await ayse.GetAsync($"{n}/names")).StatusCode.Should().Be(HttpStatusCode.Forbidden, "names are for those who see everything, never a caregiver");

        var added = (await (await mert.PostAsJsonAsync($"{n}/names/added", new { baby = 0, name = "ada" })).Content.ReadFromJsonAsync<NamesBody>())!;
        added.Added.Should().Equal(new NameAddedBody("Ada", true));
        added.Mine.Should().BeEmpty("adding is not liking");
        (await guler.GetFromJsonAsync<NamesBody>($"{n}/names"))!.Added.Should().Equal(new NameAddedBody("Ada", false));
        (await guler.DeleteAsync($"{n}/names/added?baby=0&name=Ada")).StatusCode.Should().Be(HttpStatusCode.Forbidden);

        var chosen = (await (await guler.PutAsJsonAsync($"{n}/names/chosen", new { baby = 0, name = "Ada" })).Content.ReadFromJsonAsync<NamesBody>())!;
        chosen.Chosen.Should().Be("Ada");
        var forMert = (await mert.GetFromJsonAsync<List<ChosenPregnancyBody>>(n[..n.LastIndexOf('/')]))!.Single();
        forMert.Nickname.Should().Be("Fıstık", "it stays a surprise");
        forMert.ChosenNames.Should().Equal("Ada");
        (await ayse.GetFromJsonAsync<List<ChosenPregnancyBody>>(n[..n.LastIndexOf('/')]))!.Single().ChosenNames.Should().BeNull();

        await mert.PutAsJsonAsync($"{n}/names/chosen", new { baby = 0, name = "Ada", showAsNickname = true });
        (await ayse.GetFromJsonAsync<List<ChosenPregnancyBody>>(n[..n.LastIndexOf('/')]))!.Single().Nickname.Should().Be("Ada");
        (await (await mert.PutAsJsonAsync($"{n}/names/chosen", new { baby = 0, name = (string?)null })).Content.ReadFromJsonAsync<NamesBody>())!.Chosen
            .Should().BeNull();

        (await mert.DeleteAsync($"{n}/names/added?baby=0&name=ADA")).StatusCode.Should().Be(HttpStatusCode.OK);
        (await guler.GetFromJsonAsync<NamesBody>($"{n}/names"))!.Added.Should().BeEmpty();
    }
}
