using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using FluentAssertions;

namespace Hally.Api.Tests;

public record PhotoBody(string? PhotoUrl);
public record PhotoMemberBody(Guid UserId, string DisplayName, string Role, string? PhotoUrl);
public record PhotoFamilyBody(Guid Id, string? PhotoUrl, List<PhotoMemberBody> Members);
public record PhotoInvitePreviewBody(string FamilyName, string Status, string? PhotoUrl);

[Collection(ApiCollection.Name)]
public class FamilyPhotoTests(HallyApiFactory api)
{
    private static readonly byte[] Png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 1, 2, 3, 4];
    private static readonly byte[] Jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 0x4A, 0x46, 0x49, 0x46, 0, 1];

    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private async Task<(HttpClient Parent, HttpClient Caregiver, Guid FamilyId)> FamilyAsync()
    {
        var parent = await api.SignInAsync(Email(), "Ayşe");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var invite = (await (await parent.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", new { role = "caregiver" }))
            .Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var caregiver = await api.SignInAsync(Email(), "Zeynep");
        (await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        return (parent, caregiver, family.Id);
    }

    private static Task<HttpResponseMessage> Upload(HttpClient client, string url, byte[] bytes)
    {
        var form = new MultipartFormDataContent();
        var file = new ByteArrayContent(bytes);
        file.Headers.ContentType = new MediaTypeHeaderValue("image/png");
        form.Add(file, "file", "photo.png");
        return client.PutAsync(url, form);
    }

    private string[] StoredFiles(Guid familyId)
    {
        var dir = Path.Combine(api.StorageRoot, familyId.ToString("N"));
        return Directory.Exists(dir) ? Directory.GetFiles(dir) : [];
    }

    [Fact]
    public async Task A_parent_sets_the_family_photo_and_every_member_sees_it()
    {
        var (parent, caregiver, familyId) = await FamilyAsync();
        var url = $"/api/v1/families/{familyId}/photo";
        (await parent.GetFromJsonAsync<PhotoFamilyBody>($"/api/v1/families/{familyId}"))!.PhotoUrl.Should().BeNull();

        var res = await Upload(parent, url, Png);
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        var photoUrl = (await res.Content.ReadFromJsonAsync<PhotoBody>())!.PhotoUrl;
        photoUrl.Should().StartWith($"{url}?v=");
        (await caregiver.GetFromJsonAsync<PhotoFamilyBody>($"/api/v1/families/{familyId}"))!.PhotoUrl.Should().Be(photoUrl);

        var photo = await caregiver.GetAsync(photoUrl);
        photo.StatusCode.Should().Be(HttpStatusCode.OK);
        photo.Content.Headers.ContentType!.MediaType.Should().Be("image/png");
        (await photo.Content.ReadAsByteArrayAsync()).Should().Equal(Png);
        var files = StoredFiles(familyId);
        files.Should().ContainSingle();
        (await File.ReadAllBytesAsync(files[0])).Should().NotContainInOrder(Png);

        // Caregivers and strangers cannot change it; strangers cannot read it.
        (await Upload(caregiver, url, Jpeg)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await caregiver.DeleteAsync(url)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        var stranger = await api.SignInAsync(Email(), "Yabancı");
        (await stranger.GetAsync(photoUrl)).StatusCode.Should().Be(HttpStatusCode.Forbidden);

        var removed = await parent.DeleteAsync(url);
        (await removed.Content.ReadFromJsonAsync<PhotoBody>())!.PhotoUrl.Should().BeNull();
        StoredFiles(familyId).Should().BeEmpty();
        (await parent.GetAsync(url)).StatusCode.Should().Be(HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task Every_adult_sets_their_own_photo_and_it_leaves_with_them()
    {
        var (parent, caregiver, familyId) = await FamilyAsync();
        var mine = $"/api/v1/families/{familyId}/members/me/photo";

        var parentUrl = (await (await Upload(parent, mine, Png)).Content.ReadFromJsonAsync<PhotoBody>())!.PhotoUrl;
        var res = await Upload(caregiver, mine, Jpeg);
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        var caregiverUrl = (await res.Content.ReadFromJsonAsync<PhotoBody>())!.PhotoUrl;

        var family = (await parent.GetFromJsonAsync<PhotoFamilyBody>($"/api/v1/families/{familyId}"))!;
        family.Members.Single(m => m.DisplayName == "Ayşe").PhotoUrl.Should().Be(parentUrl);
        var zeynep = family.Members.Single(m => m.DisplayName == "Zeynep");
        zeynep.PhotoUrl.Should().Be(caregiverUrl).And.StartWith($"/api/v1/families/{familyId}/members/{zeynep.UserId}/photo?v=");
        var photo = await parent.GetAsync(caregiverUrl);
        photo.Content.Headers.ContentType!.MediaType.Should().Be("image/jpeg");
        StoredFiles(familyId).Should().HaveCount(2);

        (await parent.DeleteAsync($"/api/v1/families/{familyId}/members/{zeynep.UserId}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        StoredFiles(familyId).Should().ContainSingle();
        (await parent.GetAsync(caregiverUrl)).StatusCode.Should().Be(HttpStatusCode.NotFound);

        (await parent.DeleteAsync(mine)).StatusCode.Should().Be(HttpStatusCode.OK);
        StoredFiles(familyId).Should().BeEmpty();
    }

    [Fact]
    public async Task A_parent_adds_the_caregivers_photo_but_not_another_parents()
    {
        var (parent, caregiver, familyId) = await FamilyAsync();
        var f = $"/api/v1/families/{familyId}";
        var zeynep = (await parent.GetFromJsonAsync<PhotoFamilyBody>(f))!.Members.Single(m => m.DisplayName == "Zeynep");
        var url = $"{f}/members/{zeynep.UserId}/photo";

        var res = await Upload(parent, url, Jpeg);
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        var photoUrl = (await res.Content.ReadFromJsonAsync<PhotoBody>())!.PhotoUrl;
        photoUrl.Should().StartWith($"{url}?v=");
        (await caregiver.GetFromJsonAsync<PhotoFamilyBody>(f))!.Members.Single(m => m.DisplayName == "Zeynep").PhotoUrl.Should().Be(photoUrl);
        (await (await caregiver.GetAsync(photoUrl)).Content.ReadAsByteArrayAsync()).Should().Equal(Jpeg);

        // The caregiver cannot set someone else's photo, and a parent's photo is the parent's own.
        var ayse = (await parent.GetFromJsonAsync<PhotoFamilyBody>(f))!.Members.Single(m => m.DisplayName == "Ayşe");
        (await Upload(caregiver, $"{f}/members/{ayse.UserId}/photo", Png)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await Upload(parent, $"{f}/members/{ayse.UserId}/photo", Png)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        var stranger = await api.SignInAsync(Email(), "Yabancı");
        (await Upload(stranger, url, Png)).StatusCode.Should().Be(HttpStatusCode.Forbidden);

        (await (await parent.DeleteAsync(url)).Content.ReadFromJsonAsync<PhotoBody>())!.PhotoUrl.Should().BeNull();
        StoredFiles(familyId).Should().BeEmpty();
    }

    [Fact]
    public async Task A_new_photo_replaces_a_drawn_look_so_it_shows()
    {
        var (_, caregiver, familyId) = await FamilyAsync();
        var f = $"/api/v1/families/{familyId}";
        (await caregiver.PutAsJsonAsync($"{f}/members/me/look", new { look = "grandma:lavender" })).StatusCode.Should().Be(HttpStatusCode.OK);

        (await Upload(caregiver, $"{f}/members/me/photo", Jpeg)).StatusCode.Should().Be(HttpStatusCode.OK);

        var me = (await caregiver.GetFromJsonAsync<LookFamilyBody>(f))!.Members.Single(m => m.DisplayName == "Zeynep");
        me.Look.Should().BeNull();
    }

    [Fact]
    public async Task The_invited_person_sees_the_family_photo_while_the_invitation_is_pending()
    {
        var (parent, _, familyId) = await FamilyAsync();
        var invite = (await (await parent.PostIdempotentAsync($"/api/v1/families/{familyId}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var anonymous = api.CreateClient();
        (await anonymous.GetFromJsonAsync<PhotoInvitePreviewBody>($"/api/v1/invitations/{invite.Token}"))!.PhotoUrl.Should().BeNull();

        await Upload(parent, $"/api/v1/families/{familyId}/photo", Png);
        var preview = (await anonymous.GetFromJsonAsync<PhotoInvitePreviewBody>($"/api/v1/invitations/{invite.Token}"))!;
        preview.PhotoUrl.Should().StartWith($"/api/v1/invitations/{invite.Token}/photo?v=");
        (await (await anonymous.GetAsync(preview.PhotoUrl)).Content.ReadAsByteArrayAsync()).Should().Equal(Png);

        var joiner = await api.SignInAsync(Email(), "Mehmet");
        await joiner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null);
        (await anonymous.GetAsync(preview.PhotoUrl)).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await anonymous.GetAsync("/api/v1/invitations/not-a-token/photo")).StatusCode.Should().Be(HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task Deleting_the_family_deletes_its_photos()
    {
        var parent = await api.SignInAsync(Email(), "Ayşe");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Tek" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        await Upload(parent, $"/api/v1/families/{family.Id}/photo", Png);
        await Upload(parent, $"/api/v1/families/{family.Id}/members/me/photo", Jpeg);
        StoredFiles(family.Id).Should().HaveCount(2);

        (await parent.DeleteAsync("/api/v1/me?confirm=true")).IsSuccessStatusCode.Should().BeTrue();
        StoredFiles(family.Id).Should().BeEmpty();
    }

    [Fact]
    public async Task Something_that_is_not_a_photo_is_refused()
    {
        var (parent, _, familyId) = await FamilyAsync();
        var res = await Upload(parent, $"/api/v1/families/{familyId}/photo", "not a photo"u8.ToArray());
        res.StatusCode.Should().BeOneOf(HttpStatusCode.BadRequest, HttpStatusCode.UnprocessableEntity);
        (await res.Content.ReadAsStringAsync()).Should().Contain("photo.invalid");
        StoredFiles(familyId).Should().BeEmpty();
    }
}
