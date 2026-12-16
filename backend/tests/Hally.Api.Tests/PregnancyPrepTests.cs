using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Domain.Common;

namespace Hally.Api.Tests;

public record PregnancyPrepItemBody(Guid Id, string List, string Section, string Text, bool PerBaby, Guid? AssigneeUserId, string? AssigneeName, bool Done,
    string? DoneBy);
public record PregnancyPrepPersonBody(Guid UserId, string Name);
public record PregnancyPrepBody(int BabyCount, bool Full, List<PregnancyPrepItemBody> Items, List<PregnancyPrepPersonBody> People);

/// <summary>"Hazırlık": the hospital bag, nursery and first week at home of a pregnancy.</summary>
[Collection(ApiCollection.Name)]
public class PregnancyPrepTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Guler, HttpClient Mert, Guid MertId, string Url, Guid PregnancyId)> FamilyAsync()
    {
        var guler = await api.SignInAsync(Email(), "Güler");
        var family = (await (await guler.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = TestZones.Daytime(api.Clock) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var invite = (await (await guler.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var mert = await api.SignInAsync(Email(), "Mert");
        (await mert.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();
        var members = (await guler.GetFromJsonAsync<List<MemberBody>>($"{f}/members"))!;
        var today = FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), family.TimeZoneId);
        var p = (await (await guler.PostIdempotentAsync($"{f}/pregnancies",
                new { nickname = "Fıstık", dueDate = today.AddDays(112), consent = true, babyCount = 2, nicknames = new[] { "Fıstık", "Badem" } }))
            .Content.ReadFromJsonAsync<BabiesBody>())!;
        return (guler, mert, members.Single(m => m.DisplayName == "Mert").UserId, f, p.Id);
    }

    private static async Task ShareAsync(HttpClient guler, string url, Guid pregnancyId, Guid mertId, string? view) =>
        (await guler.PutAsJsonAsync($"{url}/pregnancies/{pregnancyId}/sharing",
            new { viewers = view is null ? [] : new[] { new { userId = mertId, view } }, showToChildren = false })).EnsureSuccessStatusCode();

    [Fact]
    public async Task Lists_start_from_suggestions_once_and_twins_double_baby_items()
    {
        var (guler, _, _, url, pid) = await FamilyAsync();
        var prep = $"{url}/pregnancies/{pid}/prep";
        var body = (await guler.GetFromJsonAsync<PregnancyPrepBody>(prep))!;
        body.Full.Should().BeTrue();
        body.BabyCount.Should().Be(2);
        body.Items.Select(i => i.List).Distinct().Should().BeEquivalentTo("HospitalBag", "Nursery", "HomeWeek");
        body.Items.Where(i => i.List == "HospitalBag").Select(i => i.Section).Distinct().Should().BeEquivalentTo("Mother", "Baby", "Partner");
        body.Items.Should().Contain(i => i.Text == "Ana kucağı / oto koltuğu" && i.PerBaby && i.Section == "Baby");
        body.Items.Should().Contain(i => i.Text == "Kimlik ve sağlık kartı" && !i.PerBaby);
        body.Items.Where(i => i.List != "HospitalBag").Should().OnlyContain(i => i.Section == "None");

        // Emptying a list does not bring the suggestions back.
        foreach (var i in body.Items.Where(i => i.List == "HomeWeek"))
        {
            (await guler.DeleteAsync($"{prep}/items/{i.Id}")).EnsureSuccessStatusCode();
        }

        var again = (await guler.GetFromJsonAsync<PregnancyPrepBody>(prep))!;
        again.Items.Should().NotContain(i => i.List == "HomeWeek");
        again.Items.Count.Should().Be(body.Items.Count(i => i.List != "HomeWeek"));

        var added = (await (await guler.PostIdempotentAsync($"{prep}/items", new { list = "HomeWeek", text = "Komşuya anahtar", perBaby = false }))
            .Content.ReadFromJsonAsync<PregnancyPrepBody>())!;
        added.Items.Should().ContainSingle(i => i.List == "HomeWeek" && i.Text == "Komşuya anahtar" && i.Section == "None");
        (await guler.PostIdempotentAsync($"{prep}/items", new { list = "Garage", text = "X" })).StatusCode.Should().Be(HttpStatusCode.BadRequest);
    }

    [Fact]
    public async Task Countdown_viewers_see_and_tick_only_what_is_given_to_them()
    {
        var (guler, mert, mertId, url, pid) = await FamilyAsync();
        var prep = $"{url}/pregnancies/{pid}/prep";
        (await mert.GetAsync(prep)).StatusCode.Should().Be(HttpStatusCode.NotFound, "not shared with him");

        var body = (await guler.GetFromJsonAsync<PregnancyPrepBody>(prep))!;
        var seat = body.Items.First(i => i.Text == "Ana kucağı / oto koltuğu");
        var other = body.Items.First(i => i.Text == "Beşik ve yatak");
        (await guler.PutAsJsonAsync($"{prep}/items/{seat.Id}/assignee", new { userId = mertId })).StatusCode
            .Should().Be(HttpStatusCode.UnprocessableEntity, "he does not see the pregnancy yet");

        await ShareAsync(guler, url, pid, mertId, "Countdown");
        body = (await guler.GetFromJsonAsync<PregnancyPrepBody>(prep))!;
        body.People.Select(p => p.Name).Should().BeEquivalentTo("Güler", "Mert");
        var given = (await (await guler.PutAsJsonAsync($"{prep}/items/{seat.Id}/assignee", new { userId = mertId }))
            .Content.ReadFromJsonAsync<PregnancyPrepBody>())!;
        given.Items.Single(i => i.Id == seat.Id).AssigneeName.Should().Be("Mert");

        var mine = (await mert.GetFromJsonAsync<PregnancyPrepBody>(prep))!;
        mine.Full.Should().BeFalse();
        mine.People.Should().BeEmpty();
        mine.Items.Should().ContainSingle().Which.Id.Should().Be(seat.Id);
        (await mert.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .Contain(n => n.Kind == "PregnancyPrep" && n.Title == "Güler sana bir hazırlık işi verdi" && n.Body == "Ana kucağı / oto koltuğu");

        (await mert.PutAsJsonAsync($"{prep}/items/{other.Id}/done", new { done = true })).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await mert.PostIdempotentAsync($"{prep}/items", new { list = "Nursery", text = "X" })).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await mert.DeleteAsync($"{prep}/items/{seat.Id}")).StatusCode.Should().Be(HttpStatusCode.NotFound);
        var ticked = (await (await mert.PutAsJsonAsync($"{prep}/items/{seat.Id}/done", new { done = true })).Content.ReadFromJsonAsync<PregnancyPrepBody>())!;
        ticked.Items.Single().Done.Should().BeTrue();
        (await guler.GetFromJsonAsync<PregnancyPrepBody>(prep))!.Items.Single(i => i.Id == seat.Id).DoneBy.Should().Be("Mert");

        // She stops sharing: he no longer sees the item, and it is nobody's again.
        await ShareAsync(guler, url, pid, mertId, null);
        (await mert.GetAsync(prep)).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await guler.GetFromJsonAsync<PregnancyPrepBody>(prep))!.Items.Single(i => i.Id == seat.Id).AssigneeUserId.Should().BeNull();
    }
}
