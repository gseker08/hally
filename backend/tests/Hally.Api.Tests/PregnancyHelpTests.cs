using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Domain.Common;

namespace Hally.Api.Tests;

public record PregnancyHelpBody(Guid Id, string Text, DateOnly? Day, Guid? ClaimedByUserId, string? ClaimedBy, bool Done, Guid CreatedByUserId);
public record PregnancyFeelingDayBody(DateOnly Day, string Feeling);
public record PregnancyFeelingBody(string? Feeling, bool Told, List<PregnancyFeelingDayBody> Recent);

/// <summary>"Yardım listesi" (everyone who sees the pregnancy) and "Nasılsın?" (hers alone).</summary>
[Collection(ApiCollection.Name)]
public class PregnancyHelpTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Guler, HttpClient Mert, Guid MertId, HttpClient Zeynep, Guid ZeynepId, string Url, Guid PregnancyId, DateOnly Today)>
        FamilyAsync()
    {
        var guler = await api.SignInAsync(Email(), "Güler");
        var family = (await (await guler.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = TestZones.Daytime(api.Clock) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        async Task<HttpClient> Join(string name, string? role = null)
        {
            var invite = (await (await guler.PostIdempotentAsync($"{f}/invitations", role is null ? null : new { role })).Content.ReadFromJsonAsync<InvitationBody>())!;
            var c = await api.SignInAsync(Email(), name);
            (await c.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();
            return c;
        }

        var mert = await Join("Mert");
        // Zeynep is the caregiver: she can get the countdown, never everything.
        var zeynep = await Join("Zeynep", "caregiver");
        var members = (await guler.GetFromJsonAsync<List<MemberBody>>($"{f}/members"))!;
        var today = FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), family.TimeZoneId);
        var p = (await (await guler.PostIdempotentAsync($"{f}/pregnancies", new { nickname = "Fıstık", dueDate = today.AddDays(112), consent = true }))
            .Content.ReadFromJsonAsync<BabiesBody>())!;
        return (guler, mert, members.Single(m => m.DisplayName == "Mert").UserId, zeynep, members.Single(m => m.DisplayName == "Zeynep").UserId, f, p.Id,
            today);
    }

    private static async Task ShareAsync(HttpClient guler, string url, Guid pregnancyId, params object[] viewers) =>
        (await guler.PutAsJsonAsync($"{url}/pregnancies/{pregnancyId}/sharing", new { viewers, showToChildren = false })).EnsureSuccessStatusCode();

    private static Task<InboxBody?> Inbox(HttpClient c) => c.GetFromJsonAsync<InboxBody>("/api/v1/me/notifications");

    [Fact]
    public async Task Everyone_who_sees_the_pregnancy_can_say_ben_alirim()
    {
        var (guler, mert, mertId, zeynep, zeynepId, url, pid, today) = await FamilyAsync();
        var help = $"{url}/pregnancies/{pid}/help";
        await ShareAsync(guler, url, pid, new { userId = mertId, view = "Full" }, new { userId = zeynepId, view = "Countdown" });

        var res = await guler.PostIdempotentAsync(help, new { text = "Cuma akşam yemeği", day = today.AddDays(2) });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var dinner = (await res.Content.ReadFromJsonAsync<PregnancyHelpBody>())!;
        (await Inbox(zeynep))!.Items.Should().Contain(n => n.Kind == "PregnancyHelp" && n.Title == "Güler yardım listesine ekledi" && n.Body.StartsWith("Cuma akşam yemeği"));
        (await Inbox(mert))!.Items.Should().Contain(n => n.Kind == "PregnancyHelp");

        (await zeynep.PostIdempotentAsync(help, new { text = "X" })).StatusCode.Should().Be(HttpStatusCode.Forbidden, "a caregiver cannot add");
        (await zeynep.PutAsJsonAsync($"{help}/{dinner.Id}/done", new { done = true })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        var taken = (await (await zeynep.PostAsync($"{help}/{dinner.Id}/claim", null)).Content.ReadFromJsonAsync<PregnancyHelpBody>())!;
        taken.ClaimedBy.Should().Be("Zeynep");
        (await Inbox(guler))!.Items.Should().Contain(n => n.Kind == "PregnancyHelpTaken" && n.Title == "Zeynep üstlendi");
        (await mert.PostAsync($"{help}/{dinner.Id}/claim", null)).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "Zeynep has it");
        (await zeynep.PutAsJsonAsync($"{help}/{dinner.Id}/done", new { done = true })).EnsureSuccessStatusCode();
        (await mert.GetFromJsonAsync<List<PregnancyHelpBody>>(help))!.Single().Done.Should().BeTrue();

        // Done things drop off after a week.
        api.Clock.Advance(TimeSpan.FromDays(8));
        try
        {
            (await guler.GetFromJsonAsync<List<PregnancyHelpBody>>(help))!.Should().BeEmpty();
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromDays(-8));
        }

        // She stops sharing with Zeynep: the list is gone for her.
        await ShareAsync(guler, url, pid, new { userId = mertId, view = "Full" });
        (await zeynep.GetAsync(help)).StatusCode.Should().Be(HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task Nasilsin_is_hers_alone_and_tells_her_partner_only_when_she_wants()
    {
        var (guler, mert, mertId, zeynep, zeynepId, url, pid, _) = await FamilyAsync();
        var feeling = $"{url}/pregnancies/{pid}/feeling";
        await ShareAsync(guler, url, pid, new { userId = mertId, view = "Full" }, new { userId = zeynepId, view = "Countdown" });

        (await guler.GetFromJsonAsync<PregnancyFeelingBody>(feeling))!.Feeling.Should().BeNull();
        (await mert.GetAsync(feeling)).StatusCode.Should().Be(HttpStatusCode.NotFound, "even the partner never sees it");
        (await guler.PutAsJsonAsync(feeling, new { feeling = "Sleepy" })).StatusCode.Should().Be(HttpStatusCode.BadRequest);

        var tired = (await (await guler.PutAsJsonAsync(feeling, new { feeling = "Tired", tell = true })).Content.ReadFromJsonAsync<PregnancyFeelingBody>())!;
        tired.Feeling.Should().Be("Tired");
        tired.Told.Should().BeFalse("only Destek lazım is ever told");
        (await Inbox(mert))!.Items.Should().NotContain(n => n.Kind == "PregnancySupport");

        (await guler.PutAsJsonAsync(feeling, new { feeling = "NeedSupport", tell = false })).EnsureSuccessStatusCode();
        (await Inbox(mert))!.Items.Should().NotContain(n => n.Kind == "PregnancySupport");

        var told = (await (await guler.PutAsJsonAsync(feeling, new { feeling = "NeedSupport", tell = true })).Content.ReadFromJsonAsync<PregnancyFeelingBody>())!;
        told.Told.Should().BeTrue();
        told.Recent.Should().ContainSingle();
        (await Inbox(mert))!.Items.Should().ContainSingle(n => n.Kind == "PregnancySupport").Which.Title.Should().Be("Güler bugün biraz desteğe ihtiyaç duyuyor");
        (await Inbox(zeynep))!.Items.Should().NotContain(n => n.Kind == "PregnancySupport", "the countdown is not told");
    }
}
