using System.Net;
using System.Net.Http.Json;
using FluentAssertions;

namespace Hally.Api.Tests;

public record ChildChatMessageBody(Guid Id, Guid? SenderUserId, Guid? SenderChildId, string? SenderName, string Body, DateTimeOffset CreatedAt, bool HasPhoto);
public record ChildChatSummaryBody(string Key, string Kind, Guid? OtherUserId, string? OtherName, ChildChatMessageBody? LastMessage, int Unread,
    Guid? ChildId, bool Paired);
public record ChildChatListBody(List<ChildChatSummaryBody> Chats, int TotalUnread);

[Collection(ApiCollection.Name)]
public class ChildChatTests(HallyApiFactory api)
{
    private sealed record Setup(HttpClient Owner, Guid OwnerId, string OwnerToken, Guid FamilyId);

    private async Task<Setup> FamilyAsync()
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Elif Yılmaz");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = "Etc/GMT" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        // Children's phones are quiet at night; keep the clock-dependent rule out of these tests.
        await owner.PutAsJsonAsync($"/api/v1/families/{family.Id}/call-settings", new { caregiverCanCallChildren = false, childQuietHours = false });
        var token = $"tok-{Guid.NewGuid():N}";
        await owner.PutAsJsonAsync("/api/v1/me/devices", new { platform = "android", token });
        var ownerId = (await owner.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        return new Setup(owner, ownerId, token, family.Id);
    }

    private async Task<Guid> ChildAsync(Setup s, string name) =>
        (await (await s.Owner.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/children", new { firstName = name }))
            .Content.ReadFromJsonAsync<ChildBody>())!.Id;

    private async Task<(HttpClient Kid, string Push)> PairAsync(Setup s, Guid childId)
    {
        var code = (await (await s.Owner.PostAsync($"/api/v1/families/{s.FamilyId}/children/{childId}/pairing-code", null))
            .Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code }))
            .Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        var push = $"kid-{Guid.NewGuid():N}";
        await kid.PutAsJsonAsync("/api/v1/child/push-token", new { token = push });
        return (kid, push);
    }

    private List<Hally.Api.Features.Notifications.PushMessage> PushesTo(string token)
    {
        lock (api.Push.Sent)
        {
            return api.Push.Sent.Where(p => p.Token == token).Select(p => p.Message).ToList();
        }
    }

    [Fact]
    public async Task A_parent_and_a_child_phone_message_each_other()
    {
        var s = await FamilyAsync();
        var deniz = await ChildAsync(s, "Deniz");
        var ela = await ChildAsync(s, "Ela");
        var (kid, kidPush) = await PairAsync(s, deniz);

        // The parent's chat list has a chat per child; Ela has no paired phone yet.
        var list = (await s.Owner.GetFromJsonAsync<ChildChatListBody>($"/api/v1/families/{s.FamilyId}/chats"))!;
        list.Chats.Where(c => c.Kind == "Child").Select(c => (c.Key, c.OtherName, c.Paired))
            .Should().Equal(($"child:{deniz}", "Deniz", true), ($"child:{ela}", "Ela", false));

        var sent = await s.Owner.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/chats/child:{deniz}/messages", new { body = "Eve geldin mi?" });
        sent.StatusCode.Should().Be(HttpStatusCode.Created);
        var toKid = PushesTo(kidPush).Should().ContainSingle().Subject;
        toKid.Title.Should().Be("Elif");
        toKid.Body.Should().Be("Eve geldin mi?");
        toKid.Data["kind"].Should().Be("ChildMessage");
        toKid.Data["chatKey"].Should().Be(s.OwnerId.ToString());

        // The child sees the parents (only) and the unread message.
        var kidList = (await kid.GetFromJsonAsync<ChildChatListBody>("/api/v1/child/chats"))!;
        kidList.Chats.Should().ContainSingle().Which.Should().Match<ChildChatSummaryBody>(c => c.OtherUserId == s.OwnerId && c.Unread == 1);
        kidList.TotalUnread.Should().Be(1);
        (await kid.PostAsync($"/api/v1/child/chats/{s.OwnerId}/read", null)).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await kid.GetFromJsonAsync<ChildChatListBody>("/api/v1/child/chats"))!.TotalUnread.Should().Be(0);

        api.Clock.Advance(TimeSpan.FromSeconds(1)); // the test clock stands still; real messages are never at the same instant
        var reply = await kid.PostAsJsonAsync($"/api/v1/child/chats/{s.OwnerId}/messages", new { body = "Geldim 🏠" });
        reply.StatusCode.Should().Be(HttpStatusCode.Created);
        var msg = (await reply.Content.ReadFromJsonAsync<ChildChatMessageBody>())!;
        msg.SenderUserId.Should().BeNull();
        msg.SenderChildId.Should().Be(deniz);
        msg.SenderName.Should().Be("Deniz");
        var toParent = PushesTo(s.OwnerToken).Last();
        toParent.Title.Should().Be("Deniz");
        toParent.Data["chatKey"].Should().Be($"child:{deniz}");

        var thread = await s.Owner.GetFromJsonAsync<List<ChildChatMessageBody>>($"/api/v1/families/{s.FamilyId}/chats/child:{deniz}/messages");
        thread!.Select(m => m.Body).Should().Equal("Eve geldin mi?", "Geldim 🏠");
        var chat = (await s.Owner.GetFromJsonAsync<ChildChatListBody>($"/api/v1/families/{s.FamilyId}/chats"))!.Chats.Single(c => c.Key == $"child:{deniz}");
        chat.Unread.Should().Be(1);
        chat.LastMessage!.Body.Should().Be("Geldim 🏠");
    }

    [Fact]
    public async Task A_caregiver_messages_children_only_when_the_parents_allow_it()
    {
        var s = await FamilyAsync();
        var deniz = await ChildAsync(s, "Deniz");
        var (kid, _) = await PairAsync(s, deniz);
        var invite = (await (await s.Owner.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/invitations", new { role = "caregiver" }))
            .Content.ReadFromJsonAsync<InvitationBody>())!;
        var caregiver = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Zeynep");
        await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        var caregiverId = (await caregiver.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;

        // The caregiver still has a direct chat with the parent, but no child chat.
        var chats = (await caregiver.GetFromJsonAsync<ChildChatListBody>($"/api/v1/families/{s.FamilyId}/chats"))!.Chats;
        chats.Should().Contain(c => c.Kind == "Direct" && c.OtherUserId == s.OwnerId);
        chats.Should().NotContain(c => c.Kind == "Child");
        (await caregiver.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/chats/child:{deniz}/messages", new { body = "Merhaba" }))
            .StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await kid.GetFromJsonAsync<ChildChatListBody>("/api/v1/child/chats"))!.Chats.Should().NotContain(c => c.OtherUserId == caregiverId);
        (await kid.PostAsJsonAsync($"/api/v1/child/chats/{caregiverId}/messages", new { body = "Merhaba" }))
            .StatusCode.Should().Be(HttpStatusCode.NotFound);

        await s.Owner.PutAsJsonAsync($"/api/v1/families/{s.FamilyId}/call-settings", new { caregiverCanCallChildren = true, childQuietHours = false });
        api.Clock.Advance(TimeSpan.FromSeconds(1));
        (await caregiver.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/chats/child:{deniz}/messages", new { body = "Merhaba Deniz" }))
            .StatusCode.Should().Be(HttpStatusCode.Created);
        var kidChats = (await kid.GetFromJsonAsync<ChildChatListBody>("/api/v1/child/chats"))!.Chats;
        kidChats.Select(c => c.OtherName).Should().Equal("Elif Yılmaz", "Zeynep");
        kidChats.Single(c => c.OtherUserId == caregiverId).Unread.Should().Be(1);
    }

    [Fact]
    public async Task A_child_cannot_read_another_childs_chats()
    {
        var s = await FamilyAsync();
        var deniz = await ChildAsync(s, "Deniz");
        var ela = await ChildAsync(s, "Ela");
        var (denizPhone, _) = await PairAsync(s, deniz);
        var (elaPhone, _) = await PairAsync(s, ela);
        await s.Owner.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/chats/child:{deniz}/messages", new { body = "Sadece Deniz için" });

        (await elaPhone.GetFromJsonAsync<List<ChildChatMessageBody>>($"/api/v1/child/chats/{s.OwnerId}/messages"))!.Should().BeEmpty();
        (await denizPhone.GetFromJsonAsync<List<ChildChatMessageBody>>($"/api/v1/child/chats/{s.OwnerId}/messages"))!.Should().ContainSingle();
        // Children's phones have no access to the adults' chat endpoints.
        (await denizPhone.GetAsync($"/api/v1/families/{s.FamilyId}/chats")).StatusCode.Should().BeOneOf(HttpStatusCode.Unauthorized, HttpStatusCode.Forbidden);
    }
}
