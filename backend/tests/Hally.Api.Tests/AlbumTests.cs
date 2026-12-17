using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using FluentAssertions;

namespace Hally.Api.Tests;

public record AlbumPhotoBody(Guid Id, Guid MessageId, string? ChatKey, bool FromFamilyChat, Guid SenderUserId, string? SenderName, string Caption,
    DateTimeOffset TakenAt, bool Favorite, List<Guid> ChildIds, bool CanRemove);

[Collection(ApiCollection.Name)]
public class AlbumTests(HallyApiFactory api)
{
    private static readonly byte[] Png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 1, 2, 3, 4];

    private async Task<(HttpClient Client, Guid Id)> JoinAsync(HttpClient parent, string f, string name, object? body)
    {
        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", body)).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var client = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", name);
        (await client.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();
        return (client, (await client.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id);
    }

    private static async Task<PhotoMessageBody> SendPhoto(HttpClient from, string f, string key, string? caption = null)
    {
        var form = new MultipartFormDataContent();
        var file = new ByteArrayContent(Png);
        file.Headers.ContentType = new MediaTypeHeaderValue("image/png");
        form.Add(file, "file", "photo.png");
        if (caption is not null)
        {
            form.Add(new StringContent(caption), "caption");
        }

        var request = new HttpRequestMessage(HttpMethod.Post, $"{f}/chats/{key}/photos") { Content = form };
        request.Headers.Add("Idempotency-Key", Guid.NewGuid().ToString());
        var res = await from.SendAsync(request);
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        return (await res.Content.ReadFromJsonAsync<PhotoMessageBody>())!;
    }

    [Fact]
    public async Task Family_chat_photos_fill_the_album_for_every_adult_and_direct_ones_only_when_added()
    {
        var parent = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Şeker" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var parentId = (await parent.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;
        var ela = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var (dad, dadId) = await JoinAsync(parent, f, "Mehmet", null);
        var (nanny, _) = await JoinAsync(parent, f, "Ayşe", new { role = "caregiver" });
        var (grandma, _) = await JoinAsync(parent, f, "Fatma", new { role = "relative", kinship = "PaternalGrandmother" });

        var cake = await SendPhoto(dad, f, "family", "Anneannenin pastası");
        var park = await SendPhoto(nanny, f, "family");
        var direct = await SendPhoto(parent, f, dadId.ToString(), "Sadece sana");
        await parent.PostIdempotentAsync($"{f}/chats/family/messages", new { body = "Yazı albüme girmez" });

        var album = (await grandma.GetFromJsonAsync<List<AlbumPhotoBody>>($"{f}/album"))!;
        album.Select(p => p.MessageId).Should().Equal(park.Id, cake.Id);
        album[1].Should().Match<AlbumPhotoBody>(p => p.Caption == "Anneannenin pastası" && p.SenderName == "Mehmet" && p.ChatKey == "family" && !p.CanRemove);

        // "Albüme ekle" from the direct chat: only someone in that chat can, and then everyone sees it (without "Sohbette gör").
        (await nanny.PostAsJsonAsync($"{f}/album", new { messageId = direct.Id })).StatusCode.Should().Be(HttpStatusCode.NotFound);
        var added = (await (await dad.PostAsJsonAsync($"{f}/album", new { messageId = direct.Id })).Content.ReadFromJsonAsync<AlbumPhotoBody>())!;
        added.Should().Match<AlbumPhotoBody>(p => !p.FromFamilyChat && p.ChatKey == parentId.ToString() && p.CanRemove);
        var forNanny = (await nanny.GetFromJsonAsync<List<AlbumPhotoBody>>($"{f}/album"))!;
        forNanny.Should().HaveCount(3);
        forNanny.Single(p => p.MessageId == direct.Id).ChatKey.Should().BeNull();
        (await (await nanny.GetAsync($"{f}/album/{added.Id}/photo")).Content.ReadAsByteArrayAsync()).Should().Equal(Png);

        // Tag and favourite; filters.
        var cakeId = album[1].Id;
        (await grandma.PutAsJsonAsync($"{f}/album/{cakeId}", new { favorite = true, childIds = new[] { ela.Id } })).EnsureSuccessStatusCode();
        (await parent.GetFromJsonAsync<List<AlbumPhotoBody>>($"{f}/album?childId={ela.Id}"))!.Select(p => p.Id).Should().Equal(cakeId);
        (await parent.GetFromJsonAsync<List<AlbumPhotoBody>>($"{f}/album?favorites=true"))!.Select(p => p.Id).Should().Equal(cakeId);

        // A caregiver for Can only: they can't tag Ela, and tagging Can keeps Ela's tag.
        var can = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Can" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var (sitter, _) = await JoinAsync(parent, f, "Zeynep", new { role = "caregiver", childIds = new[] { can.Id } });
        var parkId = album[0].Id;
        (await sitter.PutAsJsonAsync($"{f}/album/{parkId}", new { childIds = new[] { ela.Id } })).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await sitter.PutAsJsonAsync($"{f}/album/{cakeId}", new { childIds = new[] { can.Id } })).EnsureSuccessStatusCode();
        (await parent.GetFromJsonAsync<List<AlbumPhotoBody>>($"{f}/album?childId={ela.Id}"))!.Select(p => p.Id).Should().Equal(cakeId);
        (await parent.GetFromJsonAsync<List<AlbumPhotoBody>>($"{f}/album?childId={can.Id}"))!.Select(p => p.Id).Should().Equal(cakeId);

        // "Albümden çıkar": a relative who did not send it cannot; a parent can, the message stays and the photo does not come back.
        (await grandma.DeleteAsync($"{f}/album/{cakeId}")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await parent.DeleteAsync($"{f}/album/{cakeId}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await dad.GetFromJsonAsync<List<AlbumPhotoBody>>($"{f}/album"))!.Should().NotContain(p => p.MessageId == cake.Id);
        (await dad.GetFromJsonAsync<List<PhotoMessageBody>>($"{f}/chats/family/messages"))!.Should().Contain(m => m.Id == cake.Id);

        // Deleting the message removes it from the album; only the sender may delete.
        (await parent.DeleteAsync($"{f}/chats/family/messages/{park.Id}")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await nanny.DeleteAsync($"{f}/chats/family/messages/{park.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await dad.GetFromJsonAsync<List<AlbumPhotoBody>>($"{f}/album"))!.Select(p => p.MessageId).Should().Equal(direct.Id);
        (await dad.GetFromJsonAsync<List<PhotoMessageBody>>($"{f}/chats/family/messages"))!.Should().NotContain(m => m.Id == park.Id);
    }
}
