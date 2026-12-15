using System.Net;
using System.Net.Http.Json;
using FluentAssertions;

namespace Hally.Api.Tests;

public record KickBody(Guid Id, DateTimeOffset At, string? Note, bool First, List<Guid> FeltBy);
public record MemoryBody(Guid Id, string Kind, string? Title, DateOnly On, int Week, string? Note, List<Guid> FeltBy);

/// <summary>"Kıpırdadı!" and "İlkler": only she logs; whom she shares everything with reads and says "Ben de hissettim".</summary>
[Collection(ApiCollection.Name)]
public class PregnancyKickTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    [Fact]
    public async Task The_first_kick_becomes_a_memory_and_tells_only_those_who_see_everything()
    {
        var guler = await api.SignInAsync(Email(), "Güler");
        var family = (await (await guler.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var mert = await api.SignInAsync(Email(), "Mert");
        var mertInvite = (await (await guler.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        await mert.PostIdempotentAsync($"/api/v1/invitations/{mertInvite.Token}/accept", null);
        var members = (await guler.GetFromJsonAsync<List<MemberBody>>($"{f}/members"))!;
        var mertId = members.Single(m => m.DisplayName == "Mert").UserId;
        var today = DateOnly.FromDateTime(api.Clock.GetUtcNow().UtcDateTime);
        var p = (await (await guler.PostIdempotentAsync($"{f}/pregnancies", new { nickname = "Fıstık", dueDate = today.AddDays(130), consent = true }))
            .Content.ReadFromJsonAsync<ClosedPregnancyBody>())!;
        var k = $"{f}/pregnancies/{p.Id}";

        (await mert.GetAsync($"{k}/kicks")).StatusCode.Should().Be(HttpStatusCode.NotFound, "not shared yet");
        (await guler.PutAsJsonAsync($"{k}/sharing", new { viewers = new object[] { new { userId = mertId, view = "Full" } }, showToChildren = false }))
            .IsSuccessStatusCode.Should().BeTrue();

        (await mert.PostIdempotentAsync($"{k}/kicks", new { })).StatusCode.Should().Be(HttpStatusCode.Forbidden, "only she logs");
        (await guler.PostIdempotentAsync($"{k}/kicks", new { at = api.Clock.GetUtcNow().AddHours(2) })).StatusCode
            .Should().Be(HttpStatusCode.UnprocessableEntity, "never ahead");

        var first = (await (await guler.PostIdempotentAsync($"{k}/kicks", new { note = "Kanepede" })).Content.ReadFromJsonAsync<KickBody>())!;
        first.First.Should().BeTrue();
        var second = (await (await guler.PostIdempotentAsync($"{k}/kicks", new { })).Content.ReadFromJsonAsync<KickBody>())!;
        second.First.Should().BeFalse();

        (await mert.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .ContainSingle(n => n.Kind == "PregnancyFirstKick").Which.Title.Should().Be("Fıstık ilk kez kıpırdadı!");

        (await mert.GetFromJsonAsync<List<KickBody>>($"{k}/kicks"))!.Should().HaveCount(2);
        var felt = (await (await mert.PostAsync($"{k}/kicks/{first.Id}/felt", null)).Content.ReadFromJsonAsync<KickBody>())!;
        felt.FeltBy.Should().Equal(mertId);
        (await mert.PostAsync($"{k}/kicks/{first.Id}/felt", null)).IsSuccessStatusCode.Should().BeTrue("twice is fine");
        (await guler.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .ContainSingle(n => n.Kind == "PregnancyFeltToo").Which.Title.Should().Be("Ben de hissettim · Mert");

        var memories = (await mert.GetFromJsonAsync<List<MemoryBody>>($"{k}/memories"))!;
        memories.Should().ContainSingle().Which.Should().Match<MemoryBody>(m => m.Kind == "FirstKick" && m.Note == "Kanepede" && m.FeltBy.Contains(mertId));

        (await mert.PostAsJsonAsync($"{k}/memories", new { title = "İlk ultrason", on = today })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        var custom = (await (await guler.PostAsJsonAsync($"{k}/memories", new { title = "Ela'ya söyledik", on = today.AddDays(-3) }))
            .Content.ReadFromJsonAsync<MemoryBody>())!;
        custom.Week.Should().BeGreaterThan(0);
        (await guler.PostAsJsonAsync($"{k}/memories", new { title = " ", on = today })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        (await guler.DeleteAsync($"{k}/kicks/{first.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent, "a mis-tap can be undone");
        (await guler.GetFromJsonAsync<List<MemoryBody>>($"{k}/memories"))!.Should().ContainSingle(m => m.Id == custom.Id);

        (await guler.PutAsJsonAsync($"{k}/sharing", new { viewers = new object[] { new { userId = mertId, view = "Countdown" } }, showToChildren = false }))
            .IsSuccessStatusCode.Should().BeTrue();
        (await mert.GetAsync($"{k}/kicks")).StatusCode.Should().Be(HttpStatusCode.NotFound, "countdown only");

        (await guler.DeleteAsync(k)).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await guler.GetAsync($"{k}/kicks")).StatusCode.Should().Be(HttpStatusCode.NotFound, "gone with the pregnancy");
    }
}
