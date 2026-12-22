using System.Net;
using System.Net.Http.Json;
using FluentAssertions;

namespace Hally.Api.Tests;

public record SiblingChatSummaryBody(string Key, string Kind, Guid? OtherUserId, string? OtherName, ChildChatMessageBody? LastMessage, int Unread,
    Guid? ChildId, bool Paired, Guid? ChildBId);
public record SiblingChatListBody(List<SiblingChatSummaryBody> Chats, int TotalUnread);
public record CallSettingsBody(bool CaregiverCanCallChildren, bool ChildQuietHours, bool? SiblingChat);

[Collection(ApiCollection.Name)]
public class SiblingChatTests(HallyApiFactory api)
{
    private sealed record Setup(HttpClient Owner, Guid OwnerId, Guid FamilyId);

    private async Task<Setup> FamilyAsync()
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Elif Yılmaz");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = "Etc/GMT" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        // Children's phones are quiet at night; keep the clock-dependent rule out of these tests.
        await owner.PutAsJsonAsync($"/api/v1/families/{family.Id}/call-settings", new { caregiverCanCallChildren = false, childQuietHours = false });
        var ownerId = (await owner.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        return new Setup(owner, ownerId, family.Id);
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
    public async Task Two_siblings_write_to_each_other_and_the_parents_read_along()
    {
        var s = await FamilyAsync();
        var deniz = await ChildAsync(s, "Deniz");
        var ela = await ChildAsync(s, "Ela");
        var (denizPhone, _) = await PairAsync(s, deniz);

        // Ela has no paired phone yet: no sibling chat.
        (await denizPhone.GetFromJsonAsync<SiblingChatListBody>("/api/v1/child/chats"))!.Chats.Should().NotContain(c => c.Kind == "Sibling");
        (await denizPhone.PostAsJsonAsync($"/api/v1/child/siblings/{ela}/messages", new { body = "Selam" })).StatusCode.Should().Be(HttpStatusCode.NotFound);

        var (elaPhone, elaPush) = await PairAsync(s, ela);
        var denizChats = (await denizPhone.GetFromJsonAsync<SiblingChatListBody>("/api/v1/child/chats"))!.Chats;
        denizChats.Should().ContainSingle(c => c.Kind == "Sibling").Which.Should().Match<SiblingChatSummaryBody>(c =>
            c.Key == $"sib:{ela}" && c.OtherName == "Ela" && c.ChildId == ela);
        // Two children: no group, it would repeat the 1:1 chat.
        denizChats.Should().NotContain(c => c.Kind == "Siblings");
        (await denizPhone.PostAsJsonAsync("/api/v1/child/siblings/all/messages", new { body = "Herkese" })).StatusCode.Should().Be(HttpStatusCode.NotFound);

        var sent = await denizPhone.PostAsJsonAsync($"/api/v1/child/siblings/{ela}/messages", new { body = "Oyun oynayalım mı?" });
        sent.StatusCode.Should().Be(HttpStatusCode.Created);
        var msg = (await sent.Content.ReadFromJsonAsync<ChildChatMessageBody>())!;
        msg.SenderChildId.Should().Be(deniz);
        msg.SenderName.Should().Be("Deniz");
        var push = PushesTo(elaPush).Should().ContainSingle().Subject;
        push.Title.Should().Be("Deniz");
        push.Body.Should().Be("Oyun oynayalım mı?");
        push.Data["kind"].Should().Be("ChildMessage");
        push.Data["chatKey"].Should().Be($"sib:{deniz}");

        var elaList = (await elaPhone.GetFromJsonAsync<SiblingChatListBody>("/api/v1/child/chats"))!;
        elaList.Chats.Single(c => c.Kind == "Sibling").Unread.Should().Be(1);
        elaList.TotalUnread.Should().Be(1);
        (await elaPhone.PostAsync($"/api/v1/child/siblings/{deniz}/read", null)).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await elaPhone.GetFromJsonAsync<SiblingChatListBody>("/api/v1/child/chats"))!.TotalUnread.Should().Be(0);

        api.Clock.Advance(TimeSpan.FromSeconds(1));
        (await elaPhone.PostAsJsonAsync($"/api/v1/child/siblings/{deniz}/messages", new { body = "Olur!" })).StatusCode.Should().Be(HttpStatusCode.Created);
        (await denizPhone.GetFromJsonAsync<List<ChildChatMessageBody>>($"/api/v1/child/siblings/{ela}/messages"))!
            .Select(m => (m.Body, m.SenderChildId)).Should().Equal(("Oyun oynayalım mı?", deniz), ("Olur!", ela));

        // The parent sees the chat, read-only, and it does not add to the badge.
        var parentList = (await s.Owner.GetFromJsonAsync<SiblingChatListBody>($"/api/v1/families/{s.FamilyId}/chats"))!;
        var chat = parentList.Chats.Should().ContainSingle(c => c.Kind == "Sibling").Subject;
        chat.OtherName.Should().Be(string.Compare(deniz.ToString(), ela.ToString(), StringComparison.Ordinal) < 0 ? "Deniz & Ela" : "Ela & Deniz");
        chat.Unread.Should().Be(2);
        parentList.TotalUnread.Should().Be(0);
        (await s.Owner.GetFromJsonAsync<List<ChildChatMessageBody>>($"/api/v1/families/{s.FamilyId}/chats/{chat.Key}/messages"))!
            .Select(m => m.Body).Should().Equal("Oyun oynayalım mı?", "Olur!");
        var write = await s.Owner.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/chats/{chat.Key}/messages", new { body = "Ödev bitti mi?" });
        write.StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await write.Content.ReadAsStringAsync()).Should().Contain("sibling.read_only");
    }

    [Fact]
    public async Task Three_siblings_get_a_group_and_a_caregiver_never_sees_their_chats()
    {
        var s = await FamilyAsync();
        var deniz = await ChildAsync(s, "Deniz");
        var ela = await ChildAsync(s, "Ela");
        var can = await ChildAsync(s, "Can");
        var (denizPhone, _) = await PairAsync(s, deniz);
        var (_, elaPush) = await PairAsync(s, ela);
        var (canPhone, canPush) = await PairAsync(s, can);

        var chats = (await denizPhone.GetFromJsonAsync<SiblingChatListBody>("/api/v1/child/chats"))!.Chats;
        chats.Where(c => c.Kind is "Sibling" or "Siblings").Select(c => c.Key).Should().Equal($"sib:{ela}", $"sib:{can}", "sib:all");

        (await denizPhone.PostAsJsonAsync("/api/v1/child/siblings/all/messages", new { body = "Pizza geldi!" })).StatusCode.Should().Be(HttpStatusCode.Created);
        PushesTo(elaPush).Should().ContainSingle().Which.Title.Should().Be("Deniz · Kardeşler");
        PushesTo(canPush).Should().ContainSingle().Which.Data["chatKey"].Should().Be("sib:all");
        (await canPhone.GetFromJsonAsync<SiblingChatListBody>("/api/v1/child/chats"))!.Chats.Single(c => c.Key == "sib:all").Unread.Should().Be(1);

        // Can can't read the 1:1 chat between Deniz and Ela.
        await denizPhone.PostAsJsonAsync($"/api/v1/child/siblings/{ela}/messages", new { body = "Sır" });
        (await canPhone.GetFromJsonAsync<List<ChildChatMessageBody>>($"/api/v1/child/siblings/{ela}/messages"))!.Should().BeEmpty();

        // Caregivers don't see the children's chats, even when they may message the children.
        await s.Owner.PutAsJsonAsync($"/api/v1/families/{s.FamilyId}/call-settings", new { caregiverCanCallChildren = true, childQuietHours = false });
        var invite = (await (await s.Owner.PostIdempotentAsync($"/api/v1/families/{s.FamilyId}/invitations", new { role = "caregiver" }))
            .Content.ReadFromJsonAsync<InvitationBody>())!;
        var caregiver = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Zeynep");
        await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        (await caregiver.GetFromJsonAsync<SiblingChatListBody>($"/api/v1/families/{s.FamilyId}/chats"))!.Chats
            .Should().NotContain(c => c.Kind == "Sibling" || c.Kind == "Siblings");
        (await caregiver.GetAsync($"/api/v1/families/{s.FamilyId}/chats/siblings/messages")).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await caregiver.GetAsync($"/api/v1/families/{s.FamilyId}/chats/sib:{deniz}:{ela}/messages")).StatusCode.Should().Be(HttpStatusCode.NotFound);

        // The parent sees both the group and the 1:1 chat.
        var parent = (await s.Owner.GetFromJsonAsync<SiblingChatListBody>($"/api/v1/families/{s.FamilyId}/chats"))!.Chats;
        parent.Should().Contain(c => c.Key == "siblings" && c.Kind == "Siblings");
        parent.Should().ContainSingle(c => c.Kind == "Sibling");
        (await s.Owner.GetFromJsonAsync<List<ChildChatMessageBody>>($"/api/v1/families/{s.FamilyId}/chats/siblings/messages"))!
            .Should().ContainSingle().Which.Body.Should().Be("Pizza geldi!");
    }

    [Fact]
    public async Task Parents_turn_sibling_chats_off_and_a_locked_phone_cannot_write_to_siblings()
    {
        var s = await FamilyAsync();
        var deniz = await ChildAsync(s, "Deniz");
        var ela = await ChildAsync(s, "Ela");
        var (denizPhone, _) = await PairAsync(s, deniz);
        var (_, elaPush) = await PairAsync(s, ela);

        var settings = (await s.Owner.GetFromJsonAsync<CallSettingsBody>($"/api/v1/families/{s.FamilyId}/call-settings"))!;
        settings.SiblingChat.Should().BeTrue();

        // Time is up: Deniz's phone shows the lock screen, sibling chat waits; writing to the parents still works.
        await s.Owner.PutAsJsonAsync($"/api/v1/families/{s.FamilyId}/children/{deniz}/screen-time/goal", new { dailyMinutes = 30 });
        (await denizPhone.PostAsJsonAsync("/api/v1/child/screen", new { usedSeconds = 31 * 60 })).EnsureSuccessStatusCode();
        var locked = await denizPhone.PostAsJsonAsync($"/api/v1/child/siblings/{ela}/messages", new { body = "Selam" });
        locked.StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await locked.Content.ReadAsStringAsync()).Should().Contain("sibling.locked");
        (await denizPhone.PostAsJsonAsync($"/api/v1/child/chats/{s.OwnerId}/messages", new { body = "Biraz daha süre?" })).StatusCode.Should().Be(HttpStatusCode.Created);
        PushesTo(elaPush).Should().BeEmpty();

        // Older apps send no siblingChat: the setting stays as it is.
        await s.Owner.PutAsJsonAsync($"/api/v1/families/{s.FamilyId}/call-settings", new { caregiverCanCallChildren = false, childQuietHours = false });
        (await s.Owner.GetFromJsonAsync<CallSettingsBody>($"/api/v1/families/{s.FamilyId}/call-settings"))!.SiblingChat.Should().BeTrue();

        await s.Owner.PutAsJsonAsync($"/api/v1/families/{s.FamilyId}/call-settings", new { caregiverCanCallChildren = false, childQuietHours = false, siblingChat = false });
        (await denizPhone.GetFromJsonAsync<SiblingChatListBody>("/api/v1/child/chats"))!.Chats.Should().NotContain(c => c.Kind == "Sibling");
        (await denizPhone.GetAsync($"/api/v1/child/siblings/{ela}/messages")).StatusCode.Should().Be(HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task Deleting_a_child_removes_their_sibling_chats()
    {
        var s = await FamilyAsync();
        var deniz = await ChildAsync(s, "Deniz");
        var ela = await ChildAsync(s, "Ela");
        var (denizPhone, _) = await PairAsync(s, deniz);
        await PairAsync(s, ela);
        (await denizPhone.PostAsJsonAsync($"/api/v1/child/siblings/{ela}/messages", new { body = "Selam" })).EnsureSuccessStatusCode();

        (await s.Owner.DeleteAsync($"/api/v1/families/{s.FamilyId}/children/{ela}")).IsSuccessStatusCode.Should().BeTrue();
        (await s.Owner.GetFromJsonAsync<SiblingChatListBody>($"/api/v1/families/{s.FamilyId}/chats"))!.Chats
            .Should().NotContain(c => c.Kind == "Sibling");
    }
}
