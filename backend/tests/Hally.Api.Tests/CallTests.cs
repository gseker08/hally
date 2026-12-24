using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using FluentAssertions;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.IdentityModel.Tokens;

namespace Hally.Api.Tests;

public record CallPartyBody(string Identity, string Name, string Kind, Guid? UserId, Guid? ChildId);
public record CallBody(Guid Id, Guid FamilyId, string Kind, bool Video, string Status, CallPartyBody Caller, CallPartyBody? Callee,
    List<string> Invited, List<string> InCall, DateTimeOffset StartedAt, DateTimeOffset? AnsweredAt, DateTimeOffset? EndedAt, int? DurationSeconds);
public record CallJoinBody(CallBody Call, string Url, string Token, string Room, string Identity);
public record CallContactBody(string To, CallPartyBody Party, string? Reason);

[Collection(ApiCollection.Name)]
public class CallTests(HallyApiFactory api)
{
    private sealed record Setup(HttpClient Owner, Guid OwnerId, HttpClient Partner, Guid PartnerId, Guid FamilyId, string PartnerToken);

    /// <summary>A family in a fixed-offset zone where it is now day (or night), so quiet hours are predictable.</summary>
    private string Zone(bool night)
    {
        var now = api.Clock.GetUtcNow();
        for (var h = -12; h <= 14; h++)
        {
            var local = now.ToOffset(TimeSpan.FromHours(h)).Hour;
            if (night ? local is >= 23 or < 6 : local is >= 9 and < 20)
            {
                // Etc/GMT signs are inverted: Etc/GMT-3 is UTC+3.
                return h == 0 ? "Etc/GMT" : $"Etc/GMT{(h > 0 ? "-" : "+")}{Math.Abs(h)}";
            }
        }

        throw new InvalidOperationException();
    }

    private async Task<Setup> FamilyAsync(bool night = false)
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Elif Yılmaz");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = Zone(night) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var partner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Murat Yılmaz");
        await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var token = $"tok-{Guid.NewGuid():N}";
        await partner.PutAsJsonAsync("/api/v1/me/devices", new { platform = "android", token });
        var ownerId = (await owner.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        var partnerId = (await partner.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        return new Setup(owner, ownerId, partner, partnerId, family.Id, token);
    }

    private async Task<(HttpClient Kid, Guid ChildId, string PushToken)> ChildPhoneAsync(Setup s)
    {
        var child = (await (await s.Owner.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/children", new { firstName = "Deniz" }))
            .Content.ReadFromJsonAsync<ChildBody>())!;
        var code = (await (await s.Owner.PostAsync($"/api/v1/families/{s.FamilyId}/children/{child.Id}/pairing-code", null))
            .Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code }))
            .Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        var push = $"kid-{Guid.NewGuid():N}";
        (await kid.PutAsJsonAsync("/api/v1/child/push-token", new { token = push })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        return (kid, child.Id, push);
    }

    private List<Hally.Api.Features.Notifications.PushMessage> PushesTo(string token)
    {
        lock (api.Push.Sent)
        {
            return api.Push.Sent.Where(p => p.Token == token).Select(p => p.Message).ToList();
        }
    }

    [Fact]
    public async Task A_parent_calls_the_other_parent_who_answers_and_hangs_up()
    {
        var s = await FamilyAsync();
        var res = await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = s.PartnerId.ToString(), video = true });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var start = (await res.Content.ReadFromJsonAsync<CallJoinBody>())!;
        start.Call.Status.Should().Be("Ringing");
        start.Call.Callee!.Name.Should().Be("Murat Yılmaz");
        start.Url.Should().Be("wss://rtc.hally.test");

        // The room token is a LiveKit grant for this room only, signed with the API secret.
        var jwt = new JwtSecurityTokenHandler().ReadJwtToken(start.Token);
        jwt.Issuer.Should().Be(HallyApiFactory.LiveKitKey);
        jwt.Subject.Should().Be($"u:{s.OwnerId:N}");
        jwt.Payload["video"].ToString().Should().Contain(start.Room).And.Contain("roomJoin");

        var ring = PushesTo(s.PartnerToken).Should().ContainSingle().Subject;
        ring.Data["kind"].Should().Be("CallIncoming");
        ring.Data["callId"].Should().Be(start.Call.Id.ToString());
        ring.Body.Should().Be("Görüntülü arama");
        ring.AppDrawsOnAndroid.Should().BeTrue();

        var open = await s.Partner.GetFromJsonAsync<List<CallBody>>($"/api/v1/families/{s.FamilyId}/calls/open");
        open!.Should().ContainSingle(c => c.Id == start.Call.Id);

        var accepted = (await (await s.Partner.PostAsync($"/api/v1/families/{s.FamilyId}/calls/{start.Call.Id}/accept", null))
            .Content.ReadFromJsonAsync<CallJoinBody>())!;
        accepted.Call.Status.Should().Be("Active");
        accepted.Identity.Should().Be($"u:{s.PartnerId:N}");
        accepted.Room.Should().Be(start.Room);

        api.Clock.Advance(TimeSpan.FromMinutes(6));
        var ended = (await (await s.Owner.PostAsync($"/api/v1/families/{s.FamilyId}/calls/{start.Call.Id}/leave", null))
            .Content.ReadFromJsonAsync<CallBody>())!;
        ended.Status.Should().Be("Ended");
        ended.DurationSeconds.Should().BeInRange(359, 362);

        var history = await s.Partner.GetFromJsonAsync<List<CallBody>>($"/api/v1/families/{s.FamilyId}/calls?with={s.OwnerId}");
        history!.Should().ContainSingle(c => c.Id == start.Call.Id && c.Status == "Ended");
        (await s.Partner.GetFromJsonAsync<List<CallBody>>($"/api/v1/families/{s.FamilyId}/calls?with=family"))!.Should().BeEmpty();
        // The children's chats with each other have no call cards (they listed all of the parent's calls before).
        (await s.Partner.GetFromJsonAsync<List<CallBody>>($"/api/v1/families/{s.FamilyId}/calls?with=sib:all"))!.Should().BeEmpty();
        (await s.Partner.GetFromJsonAsync<List<CallBody>>($"/api/v1/families/{s.FamilyId}/calls?with=sib:{Guid.NewGuid()}:{Guid.NewGuid()}"))!.Should().BeEmpty();
    }

    [Fact]
    public async Task Call_history_is_deleted_after_90_days()
    {
        var s = await FamilyAsync();
        var call = (await (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = s.PartnerId.ToString() }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;
        await s.Partner.PostAsync($"/api/v1/families/{s.FamilyId}/calls/{call.Id}/decline", null);

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<Hally.Infrastructure.Persistence.HallyDbContext>();
        var retention = scope.ServiceProvider.GetRequiredService<Hally.Api.Features.Notifications.RetentionJob>();
        api.Clock.Advance(TimeSpan.FromDays(89));
        try
        {
            await retention.RunAsync(CancellationToken.None);
            (await db.Calls.CountAsync(c => c.Id == call.Id)).Should().Be(1);
            api.Clock.Advance(TimeSpan.FromDays(2));
            try
            {
                await retention.RunAsync(CancellationToken.None);
            }
            finally
            {
                api.Clock.Advance(TimeSpan.FromDays(-2));
            }
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromDays(-89));
        }

        (await db.Calls.CountAsync(c => c.Id == call.Id)).Should().Be(0);
    }

    [Fact]
    public async Task An_unanswered_call_becomes_missed_and_a_declined_call_ends()
    {
        var s = await FamilyAsync();
        var call = (await (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = s.PartnerId.ToString(), video = false }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;

        api.Clock.Advance(TimeSpan.FromSeconds(50));
        var missed = await s.Owner.GetFromJsonAsync<CallBody>($"/api/v1/families/{s.FamilyId}/calls/{call.Id}");
        missed!.Status.Should().Be("Missed");
        PushesTo(s.PartnerToken).Select(p => p.Data["kind"]).Should().Equal("CallIncoming", "CallMissed");
        PushesTo(s.PartnerToken)[1].Body.Should().Be("Cevapsız sesli arama");
        (await s.Partner.PostAsync($"/api/v1/families/{s.FamilyId}/calls/{call.Id}/accept", null)).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        var second = (await (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = s.PartnerId.ToString() }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;
        var declined = (await (await s.Partner.PostAsync($"/api/v1/families/{s.FamilyId}/calls/{second.Id}/decline", null))
            .Content.ReadFromJsonAsync<CallBody>())!;
        declined.Status.Should().Be("Declined");
        // Declining stops the ringing on the decliner's other phones without showing anything.
        PushesTo(s.PartnerToken).Last().Silent.Should().BeTrue();
    }

    [Fact]
    public async Task Strangers_cannot_see_or_join_a_call()
    {
        var s = await FamilyAsync();
        var call = (await (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = s.PartnerId.ToString() }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;
        var other = await FamilyAsync();
        (await other.Owner.PostAsync($"/api/v1/families/{other.FamilyId}/calls/{call.Id}/accept", null)).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await other.Owner.PostAsync($"/api/v1/families/{s.FamilyId}/calls/{call.Id}/accept", null)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = other.OwnerId.ToString() }))
            .StatusCode.Should().Be(HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task A_caregiver_calls_the_parents_and_the_children_only_when_allowed()
    {
        var s = await FamilyAsync();
        var (kid, childId, _) = await ChildPhoneAsync(s);
        var invite = (await (await s.Owner.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/invitations", new { role = "caregiver" }))
            .Content.ReadFromJsonAsync<InvitationBody>())!;
        var caregiver = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Zeynep");
        await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        (await kid.GetFromJsonAsync<List<CallContactBody>>("/api/v1/child/calls/contacts"))!.Select(c => c.Party.Name).Should().NotContain("Zeynep");

        var contacts = await caregiver.GetFromJsonAsync<List<CallContactBody>>($"/api/v1/families/{s.FamilyId}/calls/contacts");
        contacts!.Select(c => c.Party.Name).Should().BeEquivalentTo("Elif Yılmaz", "Murat Yılmaz");
        (await caregiver.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = $"child:{childId}" })).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await caregiver.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = "family" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await caregiver.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = s.OwnerId.ToString() })).StatusCode.Should().Be(HttpStatusCode.Created);

        // Only parents change who may call whom.
        (await caregiver.PutAsJsonAsync($"/api/v1/families/{s.FamilyId}/call-settings", new { caregiverCanCallChildren = true, childQuietHours = true }))
            .StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await s.Owner.PutAsJsonAsync($"/api/v1/families/{s.FamilyId}/call-settings", new { caregiverCanCallChildren = true, childQuietHours = true }))
            .StatusCode.Should().Be(HttpStatusCode.OK);
        (await caregiver.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = $"child:{childId}" })).StatusCode.Should().Be(HttpStatusCode.Created);

        // ...and then the child's phone can call the caregiver back.
        (await kid.GetFromJsonAsync<List<CallContactBody>>("/api/v1/child/calls/contacts"))!.Select(c => c.Party.Name).Should().Contain("Zeynep");
    }

    [Fact]
    public async Task A_family_member_calls_the_children_and_joins_family_calls()
    {
        var s = await FamilyAsync();
        var (kid, childId, _) = await ChildPhoneAsync(s);
        var invite = (await (await s.Owner.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/invitations",
                new { role = "relative", kinship = "PaternalGrandmother" }))
            .Content.ReadFromJsonAsync<InvitationBody>())!;
        var grandma = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Fatma");
        await grandma.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var grandmaId = (await grandma.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;

        // No "caregiver can call the children" setting needed for a family member.
        var contacts = await grandma.GetFromJsonAsync<List<CallContactBody>>($"/api/v1/families/{s.FamilyId}/calls/contacts");
        contacts!.Select(c => c.Party.Name).Should().BeEquivalentTo("Elif Yılmaz", "Murat Yılmaz", "Deniz");
        (await grandma.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = "family" })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        var toKid = await grandma.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = $"child:{childId}" });
        toKid.StatusCode.Should().Be(HttpStatusCode.Created);
        await grandma.PostAsync($"/api/v1/families/{s.FamilyId}/calls/{(await toKid.Content.ReadFromJsonAsync<CallJoinBody>())!.Call.Id}/leave", null);

        // The child's phone can call grandma back.
        var kidContacts = await kid.GetFromJsonAsync<List<CallContactBody>>("/api/v1/child/calls/contacts");
        kidContacts!.Should().Contain(c => c.Party.Name == "Fatma" && c.Party.Kind == "Relative");
        (await kid.PostAsJsonAsync("/api/v1/child/calls", new { to = grandmaId })).StatusCode.Should().Be(HttpStatusCode.Created);

        // A family call invites the family member too.
        var family = (await (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = "family" }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;
        family.Invited.Should().Contain($"u:{grandmaId:N}");
    }

    [Fact]
    public async Task A_child_phone_calls_its_parents_and_rings_when_they_call()
    {
        var s = await FamilyAsync();
        var (kid, childId, push) = await ChildPhoneAsync(s);

        var contacts = await kid.GetFromJsonAsync<List<CallContactBody>>("/api/v1/child/calls/contacts");
        contacts!.Select(c => c.Party.Name).Should().BeEquivalentTo("Elif Yılmaz", "Murat Yılmaz");
        var res = await kid.PostAsJsonAsync("/api/v1/child/calls", new { to = s.PartnerId, video = true });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var fromKid = (await res.Content.ReadFromJsonAsync<CallJoinBody>())!;
        fromKid.Identity.Should().Be($"c:{childId:N}");
        fromKid.Call.Caller.Name.Should().Be("Deniz");
        PushesTo(s.PartnerToken).Last().Data["kind"].Should().Be("CallIncoming");
        await kid.PostAsync($"/api/v1/child/calls/{fromKid.Call.Id}/leave", null);

        var toKid = (await (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = $"child:{childId}" }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;
        PushesTo(push).Should().ContainSingle(p => p.Data["kind"] == "CallIncoming" && p.Data["callId"] == toKid.Id.ToString());
        var open = await kid.GetFromJsonAsync<List<CallBody>>("/api/v1/child/calls/open");
        open!.Should().ContainSingle(c => c.Id == toKid.Id);
        (await kid.PostAsync($"/api/v1/child/calls/{toKid.Id}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);

        // A family call rings the other parent and the child's phone.
        var family = (await (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = "family" }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;
        family.Invited.Should().BeEquivalentTo($"u:{s.PartnerId:N}", $"c:{childId:N}");
        PushesTo(s.PartnerToken).Last().Body.Should().Be("Aile görüşmesi başladı, katılmak için dokun");
    }

    [Fact]
    public async Task Children_phones_do_not_ring_at_night()
    {
        var s = await FamilyAsync(night: true);
        var (_, childId, push) = await ChildPhoneAsync(s);
        var contacts = await s.Owner.GetFromJsonAsync<List<CallContactBody>>($"/api/v1/families/{s.FamilyId}/calls/contacts");
        contacts!.Single(c => c.Party.ChildId == childId).Reason.Should().Be("quiet_hours");
        (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = $"child:{childId}" })).StatusCode
            .Should().Be(HttpStatusCode.UnprocessableEntity);
        var family = (await (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = "family" }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;
        family.Invited.Should().Equal($"u:{s.PartnerId:N}");
        PushesTo(push).Should().BeEmpty();

        await s.Owner.PutAsJsonAsync($"/api/v1/families/{s.FamilyId}/call-settings", new { caregiverCanCallChildren = false, childQuietHours = false });
        (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = $"child:{childId}" })).StatusCode.Should().Be(HttpStatusCode.Created);
    }

    [Fact]
    public async Task The_media_server_ends_a_call_through_a_signed_webhook()
    {
        var s = await FamilyAsync();
        var start = (await (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = s.PartnerId.ToString() }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!;
        await s.Partner.PostAsync($"/api/v1/families/{s.FamilyId}/calls/{start.Call.Id}/accept", null);
        var body = "{\"event\":\"room_finished\",\"room\":{\"name\":\"" + start.Room + "\"}}";

        var anon = api.CreateClient();
        var unsigned = new HttpRequestMessage(HttpMethod.Post, "/api/v1/livekit/webhook") { Content = new StringContent(body, Encoding.UTF8, "application/webhook+json") };
        (await anon.SendAsync(unsigned)).StatusCode.Should().Be(HttpStatusCode.Unauthorized);

        var hash = Convert.ToBase64String(SHA256.HashData(Encoding.UTF8.GetBytes(body)));
        var jwt = new JwtSecurityTokenHandler().WriteToken(new JwtSecurityToken(
            issuer: HallyApiFactory.LiveKitKey,
            claims: [new System.Security.Claims.Claim("sha256", hash)],
            expires: api.Clock.GetUtcNow().UtcDateTime.AddMinutes(5),
            signingCredentials: new SigningCredentials(new SymmetricSecurityKey(Encoding.UTF8.GetBytes(HallyApiFactory.LiveKitSecret)), SecurityAlgorithms.HmacSha256)));
        var signed = new HttpRequestMessage(HttpMethod.Post, "/api/v1/livekit/webhook") { Content = new StringContent(body, Encoding.UTF8, "application/webhook+json") };
        signed.Headers.TryAddWithoutValidation("Authorization", jwt);
        (await anon.SendAsync(signed)).StatusCode.Should().Be(HttpStatusCode.OK);

        (await s.Owner.GetFromJsonAsync<CallBody>($"/api/v1/families/{s.FamilyId}/calls/{start.Call.Id}"))!.Status.Should().Be("Ended");
    }

    [Fact]
    public async Task An_iphone_rings_through_voip_and_hears_the_end_through_the_normal_push()
    {
        var s = await FamilyAsync();
        var fcm = $"ios-{Guid.NewGuid():N}";
        var voip = $"voip-{Guid.NewGuid():N}";
        (await s.Owner.PutAsJsonAsync("/api/v1/me/devices", new { platform = "ios", token = fcm, voipToken = voip }))
            .StatusCode.Should().Be(HttpStatusCode.NoContent);

        var call = (await (await s.Partner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = s.OwnerId.ToString(), video = true }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;

        // Rings once, through CallKit: the VoIP push carries what the call screen shows, the normal push stays quiet.
        List<(string Token, Hally.Api.Features.Notifications.VoipCall Call)> rung;
        lock (api.Voip.Sent)
        {
            rung = api.Voip.Sent.Where(v => v.Token == voip).ToList();
        }

        var ring = rung.Should().ContainSingle().Subject.Call;
        ring.CallId.Should().Be(call.Id);
        ring.FamilyId.Should().Be(s.FamilyId);
        ring.CallerName.Should().Be("Murat Yılmaz");
        ring.Video.Should().BeTrue();
        PushesTo(fcm).Should().BeEmpty();

        // The end goes through the normal push (iOS makes every VoIP push show a new call).
        await s.Partner.PostAsync($"/api/v1/families/{s.FamilyId}/calls/{call.Id}/leave", null);
        PushesTo(fcm).Select(p => p.Data["kind"]).Should().ContainSingle().Which.Should().BeOneOf("CallEnded", "CallMissed");
        lock (api.Voip.Sent)
        {
            api.Voip.Sent.Count(v => v.Token == voip).Should().Be(1);
        }

        // Android ignores a VoIP token; an iPhone that stops sending one goes back to normal pushes.
        (await s.Owner.PutAsJsonAsync("/api/v1/me/devices", new { platform = "ios", token = fcm }))
            .StatusCode.Should().Be(HttpStatusCode.NoContent);
        await s.Partner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = s.OwnerId.ToString() });
        PushesTo(fcm).Last().Data["kind"].Should().Be("CallIncoming");
    }

    [Fact]
    public async Task A_child_iphone_rings_through_voip_and_a_dead_voip_token_is_forgotten_but_still_rings()
    {
        var s = await FamilyAsync();
        var (kid, childId, push) = await ChildPhoneAsync(s);
        var voip = $"dead-voip-{Guid.NewGuid():N}";
        (await kid.PutAsJsonAsync("/api/v1/child/push-token", new { token = push, voipToken = voip })).StatusCode.Should().Be(HttpStatusCode.NoContent);

        var call = (await (await s.Owner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = $"child:{childId}" }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;
        lock (api.Voip.Sent)
        {
            api.Voip.Sent.Should().ContainSingle(v => v.Token == voip && v.Call.CallId == call.Id);
        }

        // Apple did not take it: the call still reaches the phone, as a normal push.
        PushesTo(push).Should().ContainSingle(p => p.Data["kind"] == "CallIncoming");

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<Hally.Infrastructure.Persistence.HallyDbContext>();
        (await db.ChildDevices.AsNoTracking().SingleAsync(d => d.ChildId == childId)).VoipToken.Should().BeNull();
    }

    [Fact]
    public async Task An_iphone_whose_voip_push_apple_refuses_still_gets_the_call_as_a_normal_push()
    {
        var s = await FamilyAsync();
        var fcm = $"ios-{Guid.NewGuid():N}";
        var voip = $"fail-voip-{Guid.NewGuid():N}";
        (await s.Owner.PutAsJsonAsync("/api/v1/me/devices", new { platform = "ios", token = fcm, voipToken = voip }))
            .StatusCode.Should().Be(HttpStatusCode.NoContent);

        var call = (await (await s.Partner.PostAsJsonAsync($"/api/v1/families/{s.FamilyId}/calls", new { to = s.OwnerId.ToString(), video = true }))
            .Content.ReadFromJsonAsync<CallJoinBody>())!.Call;

        lock (api.Voip.Sent)
        {
            api.Voip.Sent.Should().ContainSingle(v => v.Token == voip && v.Call.CallId == call.Id);
        }

        PushesTo(fcm).Should().ContainSingle(p => p.Data["kind"] == "CallIncoming" && p.Data["callId"] == call.Id.ToString());

        // A refusal that is not "dead token" (e.g. a wrong key) keeps the token for the next call.
        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<Hally.Infrastructure.Persistence.HallyDbContext>();
        (await db.Devices.AsNoTracking().SingleAsync(d => d.Token == fcm)).VoipToken.Should().Be(voip);
    }
}
