using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Vault;
using Hally.Domain.Common;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record VaultFileBody(Guid Id, string ContentType, long Size);
public record VaultDocBody(Guid Id, string Title, string Category, Guid? ChildId, string? Note, DateOnly? ExpiresOn, int? DaysLeft, bool Expiring,
    bool OnHealthCard, List<Guid> CaregiverIds, List<VaultFileBody> Files);

[Collection(ApiCollection.Name)]
public class VaultTests(HallyApiFactory api)
{
    private static readonly byte[] Png = Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==");
    private static readonly byte[] Pdf = "%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF"u8.ToArray();

    private async Task<(HttpClient Client, Guid Id)> JoinAsync(HttpClient parent, string f, string name, object body)
    {
        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", body)).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var client = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", name);
        (await client.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();
        return (client, (await client.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id);
    }

    private static Task<HttpResponseMessage> UploadAsync(HttpClient client, string f, Guid docId, byte[] bytes, string name)
    {
        var form = new MultipartFormDataContent();
        var file = new ByteArrayContent(bytes);
        file.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
        form.Add(file, "file", name);
        return client.PostAsync($"{f}/vault/{docId}/files", form);
    }

    private async Task<(HttpClient Parent, string F, Guid FamilyId, Guid ChildId, string Zone)> FamilyAsync()
    {
        var zone = TestZones.Daytime(api.Clock);
        var parent = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = zone })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var child = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        return (parent, f, family.Id, child.Id, zone);
    }

    [Fact]
    public async Task Parents_keep_encrypted_pages_and_open_one_document_to_a_caregiver_but_never_to_a_relative()
    {
        var (parent, f, familyId, childId, _) = await FamilyAsync();
        var created = await parent.PostAsJsonAsync($"{f}/vault", new { title = "Aşı kartı", category = "Health", childId, onHealthCard = true });
        created.StatusCode.Should().Be(HttpStatusCode.Created);
        var card = (await created.Content.ReadFromJsonAsync<VaultDocBody>())!;
        card.OnHealthCard.Should().BeTrue();
        var policy = (await (await parent.PostAsJsonAsync($"{f}/vault", new { title = "Sağlık poliçesi", category = "Insurance" })).Content.ReadFromJsonAsync<VaultDocBody>())!;

        (await UploadAsync(parent, f, card.Id, Png, "front.png")).StatusCode.Should().Be(HttpStatusCode.OK);
        var withPdf = (await (await UploadAsync(parent, f, card.Id, Pdf, "back.pdf")).Content.ReadFromJsonAsync<VaultDocBody>())!;
        withPdf.Files.Select(x => x.ContentType).Should().Equal("image/png", "application/pdf");
        (await UploadAsync(parent, f, card.Id, "hello"u8.ToArray(), "x.txt")).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        var page = await parent.GetAsync($"{f}/vault/{card.Id}/files/{withPdf.Files[1].Id}");
        page.Content.Headers.ContentType!.MediaType.Should().Be("application/pdf");
        (await page.Content.ReadAsByteArrayAsync()).Should().Equal(Pdf);
        page.Headers.CacheControl!.NoStore.Should().BeTrue();

        var (nanny, nannyId) = await JoinAsync(parent, f, "Ayşe", new { role = "caregiver" });
        var (grandma, grandmaId) = await JoinAsync(parent, f, "Fatma", new { role = "relative", kinship = "PaternalGrandmother" });
        (await nanny.GetFromJsonAsync<List<VaultDocBody>>($"{f}/vault"))!.Should().BeEmpty("parents only by default");
        (await nanny.PostAsJsonAsync($"{f}/vault", new { title = "x", category = "Other" })).StatusCode.Should().Be(HttpStatusCode.Forbidden);

        (await parent.PutAsJsonAsync($"{f}/vault/{card.Id}/caregivers", new { userIds = new[] { grandmaId } })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        var shared = (await (await parent.PutAsJsonAsync($"{f}/vault/{card.Id}/caregivers", new { userIds = new[] { nannyId } })).Content.ReadFromJsonAsync<VaultDocBody>())!;
        shared.CaregiverIds.Should().Equal(nannyId);

        var seen = (await nanny.GetFromJsonAsync<List<VaultDocBody>>($"{f}/vault"))!;
        seen.Should().ContainSingle().Which.Should().Match<VaultDocBody>(d => d.Id == card.Id && d.CaregiverIds.Count == 0);
        (await nanny.GetAsync($"{f}/vault/{card.Id}/files/{withPdf.Files[0].Id}")).StatusCode.Should().Be(HttpStatusCode.OK);
        (await nanny.GetAsync($"{f}/vault/{policy.Id}/files/{withPdf.Files[0].Id}")).StatusCode.Should().Be(HttpStatusCode.NotFound);
        (await grandma.GetAsync($"{f}/vault")).StatusCode.Should().Be(HttpStatusCode.Forbidden);

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        (await db.AuditEntries.CountAsync(a => a.FamilyId == familyId && a.Action == "vault.opened")).Should().Be(2);

        (await parent.DeleteAsync($"{f}/vault/{card.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await parent.GetFromJsonAsync<List<VaultDocBody>>($"{f}/vault"))!.Select(d => d.Title).Should().Equal("Sağlık poliçesi");
    }

    [Fact]
    public async Task Parents_hear_once_a_month_before_a_document_expires()
    {
        var (parent, f, familyId, _, zone) = await FamilyAsync();
        var today = FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), zone);
        var id = (await (await parent.PostAsJsonAsync($"{f}/vault", new { title = "Kimlik kartı", category = "Identity", expiresOn = today.AddDays(20) }))
            .Content.ReadFromJsonAsync<VaultDocBody>())!;
        id.Should().Match<VaultDocBody>(d => d.DaysLeft == 20 && d.Expiring);
        await parent.PostAsJsonAsync($"{f}/vault", new { title = "Pasaport", category = "Identity", expiresOn = today.AddDays(200) });

        using var scope = api.Services.CreateScope();
        var job = scope.ServiceProvider.GetRequiredService<VaultService>();
        await job.ExpiryAsync(default);
        (await job.ExpiryAsync(default)).Should().Be(0, "once per document");
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var note = await db.Notifications.SingleAsync(n => n.FamilyId == familyId && n.Kind == NotificationKind.VaultExpiring);
        note.Title.Should().Be("🪪 Kimlik kartı yakında doluyor");
        note.Body.Should().StartWith("20 gün sonra doluyor");
    }
}
