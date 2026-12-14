using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Elder;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record PausedPersonBody(Guid Id, string FirstName, string Kind, DateTimeOffset? PausedAt);
public record PausedFamilyBody(Guid Id, List<PausedPersonBody> Children);
public record EasyHomePausedBody(Guid PersonId, bool Paused);
public record ClosedPregnancyBody(Guid Id, bool Mine, DateTimeOffset? ClosedAt, DateTimeOffset? BornAt);

/// <summary>"Ara ver" / "Geri aç" for a relative, and closing a pregnancy without a birth.</summary>
[Collection(ApiCollection.Name)]
public class PauseTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    [Fact]
    public async Task Pausing_a_relative_keeps_everything_but_stops_their_phone_and_the_check_in()
    {
        var owner = await api.SignInAsync(Email(), "Güler Şeker");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var invite = (await (await owner.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var partner = await api.SignInAsync(Email(), "Mert Şeker");
        await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var ayten = (await (await owner.PostIdempotentAsync($"{f}/children",
            new { firstName = "Ayten", birthYear = 1948, kind = "Elder", relation = "Mother", consent = true })).Content.ReadFromJsonAsync<PersonBody>())!;
        var code = (await (await owner.PostAsync($"{f}/children/{ayten.Id}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code, deviceName = "Annem" }))
            .Content.ReadFromJsonAsync<PairResultBody>())!;
        var phone = api.CreateClient();
        phone.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        var pushToken = $"elder-{Guid.NewGuid():N}";
        (await phone.PutAsJsonAsync("/api/v1/child/push-token", new { token = pushToken })).IsSuccessStatusCode.Should().BeTrue();
        var local = TimeZoneInfo.ConvertTime(api.Clock.GetUtcNow(), TimeZoneInfo.FindSystemTimeZoneById("Europe/Istanbul"));
        (await owner.PutAsJsonAsync($"{f}/children/{ayten.Id}/check-in-time", new { time = local.AddMinutes(-1).ToString("HH:mm") }))
            .StatusCode.Should().Be(HttpStatusCode.NoContent);

        var paused = (await (await owner.PostAsync($"{f}/children/{ayten.Id}/pause", null)).Content.ReadFromJsonAsync<PausedPersonBody>())!;
        paused.PausedAt.Should().NotBeNull();
        (await partner.GetFromJsonAsync<PausedFamilyBody>(f))!.Children.Single(c => c.Id == ayten.Id).PausedAt.Should().NotBeNull("kept, only marked");
        (await partner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .ContainSingle(n => n.Kind == "ProfilePaused").Which.Title.Should().Be("Ayten için ara verildi");
        (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should().NotContain(n => n.Kind == "ProfilePaused");

        (await phone.GetFromJsonAsync<EasyHomePausedBody>("/api/v1/elder/home"))!.Paused.Should().BeTrue();
        (await phone.PostAsync("/api/v1/elder/checkin", null)).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await phone.PostAsJsonAsync("/api/v1/elder/help", new { latitude = 41.01, longitude = 28.97 })).StatusCode
            .Should().Be(HttpStatusCode.UnprocessableEntity);
        using (var scope = api.Services.CreateScope())
        {
            await scope.ServiceProvider.GetRequiredService<ElderCheckInJob>().RunAsync(default);
        }

        lock (api.Push.Sent)
        {
            api.Push.Sent.Should().NotContain(s => s.Token == pushToken && s.Message.Data["kind"] == "CheckInAsk", "no check-in while paused");
        }

        (await partner.PostAsync($"{f}/children/{ayten.Id}/resume", null)).IsSuccessStatusCode.Should().BeTrue();
        (await phone.GetFromJsonAsync<EasyHomePausedBody>("/api/v1/elder/home"))!.Paused.Should().BeFalse();
        (await phone.PostAsync("/api/v1/elder/checkin", null)).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await owner.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Should()
            .ContainSingle(n => n.Kind == "ProfilePaused").Which.Title.Should().Be("Ayten yeniden açıldı");
    }

    [Fact]
    public async Task Closing_a_pregnancy_tells_no_one_and_keeps_it_only_for_her()
    {
        var guler = await api.SignInAsync(Email(), "Güler");
        var family = (await (await guler.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var invite = (await (await guler.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var mert = await api.SignInAsync(Email(), "Mert");
        await mert.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var mertId = (await guler.GetFromJsonAsync<List<MemberBody>>($"{f}/members"))!.Single(m => m.DisplayName == "Mert").UserId;
        var today = DateOnly.FromDateTime(api.Clock.GetUtcNow().UtcDateTime);
        var p = (await (await guler.PostIdempotentAsync($"{f}/pregnancies", new { dueDate = today.AddDays(150), consent = true }))
            .Content.ReadFromJsonAsync<ClosedPregnancyBody>())!;
        (await guler.PutAsJsonAsync($"{f}/pregnancies/{p.Id}/sharing", new { viewers = new[] { new { userId = mertId, view = "Full" } }, showToChildren = true }))
            .IsSuccessStatusCode.Should().BeTrue();
        var before = (await mert.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Count;

        (await mert.PostAsJsonAsync($"{f}/pregnancies/{p.Id}/close", new { keepRecords = true })).StatusCode.Should().Be(HttpStatusCode.Forbidden,
            "only she can close it");
        (await guler.PostAsJsonAsync($"{f}/pregnancies/{p.Id}/close", new { keepRecords = true })).StatusCode.Should().Be(HttpStatusCode.NoContent);

        (await guler.GetFromJsonAsync<List<ClosedPregnancyBody>>($"{f}/pregnancies")).Should().BeEmpty();
        (await guler.GetFromJsonAsync<List<ClosedPregnancyBody>>($"{f}/pregnancies?archived=true"))!.Should().ContainSingle()
            .Which.ClosedAt.Should().NotBeNull();
        (await mert.GetFromJsonAsync<List<ClosedPregnancyBody>>($"{f}/pregnancies?archived=true")).Should().BeEmpty("no one else sees it any more");
        (await mert.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications"))!.Items.Count.Should().Be(before, "nothing is sent");
        (await guler.PutAsJsonAsync($"{f}/pregnancies/{p.Id}/sharing", new { viewers = new[] { new { userId = mertId, view = "Full" } }, showToChildren = false }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        var next = (await (await guler.PostIdempotentAsync($"{f}/pregnancies", new { dueDate = today.AddDays(200), consent = true }))
            .Content.ReadFromJsonAsync<ClosedPregnancyBody>())!;
        (await guler.PostAsJsonAsync($"{f}/pregnancies/{next.Id}/close", new { keepRecords = false })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await guler.GetFromJsonAsync<List<ClosedPregnancyBody>>($"{f}/pregnancies?archived=true"))!.Should().ContainSingle(x => x.Id == p.Id,
            "the second one was deleted");
    }
}
