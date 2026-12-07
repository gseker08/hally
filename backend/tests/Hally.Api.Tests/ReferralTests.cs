using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using FluentAssertions;
using Hally.Domain.Billing;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record ReferralBody(string Code, int Joined, int GiftedDays, DateTimeOffset? GiftUntil, bool CanRedeem, string? InvitedBy, int Days);

public class ReferralCodeTests
{
    [Fact]
    public void Codes_use_only_unambiguous_characters_and_normalize_what_people_type()
    {
        for (var i = 0; i < 200; i++)
        {
            var code = Referral.NewCode();
            code.Should().HaveLength(Referral.CodeLength).And.NotContainAny("0", "O", "1", "I", "L");
            Referral.Normalize(code).Should().Be(code);
        }

        Referral.Normalize(" abc-23x ").Should().Be("ABC23X");
        Referral.Normalize("ABC0XY").Should().BeNull("0 is never in a code");
        Referral.Normalize("ABC").Should().BeNull();
        Referral.Normalize(null).Should().BeNull();
    }

    [Fact]
    public void Gifts_add_up_and_give_plus_without_touching_the_store_state()
    {
        var now = new DateTimeOffset(2026, 12, 6, 12, 0, 0, TimeSpan.Zero);
        var sub = new Subscription(Guid.NewGuid());
        sub.PlanAt(now, TimeSpan.Zero).Should().Be(Plan.Free);
        sub.AddGift(TimeSpan.FromDays(30), now);
        sub.AddGift(TimeSpan.FromDays(30), now.AddDays(10));
        sub.GiftUntil.Should().Be(now.AddDays(60));
        sub.StateAt(now.AddDays(59), TimeSpan.Zero).Should().Be(SubscriptionState.Gift);
        sub.PlanAt(now.AddDays(59), TimeSpan.Zero).Should().Be(Plan.Plus);
        sub.PlanAt(now.AddDays(61), TimeSpan.Zero).Should().Be(Plan.Free);

        // A gift after it ran out starts again from that day.
        sub.AddGift(TimeSpan.FromDays(30), now.AddDays(100));
        sub.GiftUntil.Should().Be(now.AddDays(130));

        // The trial stays available: a gift is not the trial.
        sub.TrialUsed.Should().BeFalse();
    }
}

[Collection(ApiCollection.Name)]
public class ReferralTests(HallyApiFactory api)
{
    private async Task<(HttpClient Client, Guid FamilyId)> Family(string name)
    {
        var client = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        var family = (await (await client.PostIdempotentAsync("/api/v1/families", new { name, timeZoneId = "Europe/Istanbul" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        return (client, family.Id);
    }

    private static async Task<ReferralBody> Get(HttpClient c, Guid familyId) =>
        (await c.GetFromJsonAsync<ReferralBody>($"/api/v1/families/{familyId}/referral"))!;

    private static Task<HttpResponseMessage> Redeem(HttpClient c, Guid familyId, string code) =>
        c.PostIdempotentAsync($"/api/v1/families/{familyId}/referral/redeem", new { code });

    private static async Task ShouldFail(HttpResponseMessage res, string code)
    {
        res.StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await res.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("code").GetString().Should().Be(code);
    }

    [Fact]
    public async Task A_new_family_using_a_code_gives_both_families_a_month_of_plus()
    {
        var (yilmaz, yilmazId) = await Family("Yılmaz");
        var (kaya, kayaId) = await Family("Kaya");

        var mine = await Get(yilmaz, yilmazId);
        mine.Code.Should().HaveLength(6);
        (await Get(yilmaz, yilmazId)).Code.Should().Be(mine.Code, "the code is made once");
        mine.CanRedeem.Should().BeTrue();
        mine.Days.Should().Be(30);

        await ShouldFail(await Redeem(yilmaz, yilmazId, mine.Code), "referral.own_family");
        await ShouldFail(await Redeem(kaya, kayaId, "ZZZZZZ"), "referral.code_invalid");

        var res = await Redeem(kaya, kayaId, mine.Code.ToLowerInvariant().Insert(3, "-"));
        res.EnsureSuccessStatusCode();
        var theirs = (await res.Content.ReadFromJsonAsync<ReferralBody>())!;
        theirs.CanRedeem.Should().BeFalse();
        theirs.InvitedBy.Should().Be("Yılmaz");
        theirs.GiftedDays.Should().Be(30);
        theirs.GiftUntil.Should().BeCloseTo(api.Clock.GetUtcNow().AddDays(30), TimeSpan.FromMinutes(1));

        await ShouldFail(await Redeem(kaya, kayaId, mine.Code), "referral.already_used");

        mine = await Get(yilmaz, yilmazId);
        mine.Joined.Should().Be(1);
        mine.GiftedDays.Should().Be(30);

        foreach (var (c, id) in new[] { (yilmaz, yilmazId), (kaya, kayaId) })
        {
            var e = (await c.GetFromJsonAsync<JsonElement>($"/api/v1/families/{id}/entitlements"))!;
            e.GetProperty("plan").GetString().Should().Be("Plus");
            e.GetProperty("state").GetString().Should().Be("Gift");
            e.GetProperty("giftUntil").GetDateTimeOffset().Should().BeAfter(api.Clock.GetUtcNow().AddDays(29));
        }

        // The inviting family hears about it; and Kaya can't send the favour straight back.
        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            (await db.Notifications.CountAsync(n => n.FamilyId == yilmazId && n.Kind == NotificationKind.ReferralJoined)).Should().Be(1);
        }

        var kayaCode = (await Get(kaya, kayaId)).Code;
        await ShouldFail(await Redeem(yilmaz, yilmazId, kayaCode), "referral.already_used");
    }

    [Fact]
    public async Task Codes_are_for_new_families_only()
    {
        var (_, _) = await Family("Eski");
        var (inviter, inviterId) = await Family("Davet");
        var code = (await Get(inviter, inviterId)).Code;
        var (old, oldId) = await Family("Eski2");

        api.Clock.Advance(TimeSpan.FromDays(15));
        try
        {
            (await Get(old, oldId)).CanRedeem.Should().BeFalse();
            await ShouldFail(await Redeem(old, oldId, code), "referral.too_late");
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromDays(-15));
        }
    }

    [Fact]
    public async Task Only_the_familys_own_members_see_its_code()
    {
        var (_, familyId) = await Family("Bakım");
        var stranger = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Elif");
        (await stranger.GetAsync($"/api/v1/families/{familyId}/referral")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }
}
