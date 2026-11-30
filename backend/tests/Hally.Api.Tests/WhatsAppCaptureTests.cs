using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using FluentAssertions;
using Hally.Api.Features.Captures;
using Hally.Api.Features.Proposals;
using Hally.Domain.Capture;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record SkippedBody(string Kind, string Title, string? Date);
public record TaggedPayloadBody(string Title, string? Date, List<Guid>? ChildIds, List<string> NeedsInfo);
public record TaggedProposalBody(Guid Id, string Kind, TaggedPayloadBody Payload);
public record BundleCaptureBody(Guid Id, string Status, List<TaggedProposalBody> Proposals, int DuplicatesSkipped, List<SkippedBody>? Skipped);

/// <summary>School announcements from WhatsApp: several files (photos + PDF) in one capture, "for whom" tagging,
/// visible duplicates, and chat exports that are read once and not kept.</summary>
[Collection(ApiCollection.Name)]
public class WhatsAppCaptureTests(HallyApiFactory api)
{
    private static string Items(params object[] items) => JsonSerializer.Serialize(new { summary = "Okul", items });

    private static object Item(string title, string? dateText, string kind = "event", string? child = null) => new
    {
        kind,
        title,
        dateText,
        date = (string?)null,
        time = (string?)null,
        childName = child,
        materials = Array.Empty<string>(),
        notes = (string?)null,
        location = (string?)null,
        confidence = "high",
        sourceQuote = (string?)null,
    };

    private async Task<(HttpClient Client, Guid FamilyId, Guid Elif, Guid Can)> Family()
    {
        var client = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        var family = (await (await client.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var elif = (await (await client.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = "Elif" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var can = (await (await client.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = "Can" })).Content.ReadFromJsonAsync<ChildBody>())!;
        return (client, family.Id, elif.Id, can.Id);
    }

    private static async Task<HttpResponseMessage> Send(HttpClient client, Guid familyId, string source, string? text = null,
        IEnumerable<(byte[] Bytes, string Type, string Name)>? files = null, IEnumerable<Guid>? childIds = null)
    {
        var form = new MultipartFormDataContent { { new StringContent(source), "source" } };
        if (text is not null)
        {
            form.Add(new StringContent(text), "text");
        }

        foreach (var (bytes, type, name) in files ?? [])
        {
            var part = new ByteArrayContent(bytes);
            part.Headers.ContentType = new MediaTypeHeaderValue(type);
            form.Add(part, "files", name);
        }

        foreach (var id in childIds ?? [])
        {
            form.Add(new StringContent(id.ToString()), "childIds");
        }

        var req = new HttpRequestMessage(HttpMethod.Post, $"/api/v1/families/{familyId}/captures") { Content = form };
        req.Headers.Add("Idempotency-Key", Guid.NewGuid().ToString());
        return await client.SendAsync(req);
    }

    [Fact]
    public async Task Screenshots_and_a_pdf_are_read_together_and_tagged_for_the_chosen_child()
    {
        var (client, familyId, elif, can) = await Family();
        api.Ai.Respond = _ => Items(Item("Veli toplantısı", "yarın"), Item("Can'ın gezisi", "yarın", child: "Can"));

        var res = await Send(client, familyId, "Share", "Ayşe Öğretmen: yarın toplantı",
            [([0xFF, 0xD8, 0xFF, 0x01], "image/jpeg", "a.jpg"), ([0x89, 0x50, 0x4E, 0x47], "image/png", "b.png"), ("%PDF-1.4 sinav"u8.ToArray(), "application/pdf", "sinav.pdf")],
            [elif]);

        res.StatusCode.Should().Be(HttpStatusCode.Created, await res.Content.ReadAsStringAsync());
        var body = (await res.Content.ReadFromJsonAsync<BundleCaptureBody>())!;
        body.Proposals.Single(p => p.Payload.Title == "Veli toplantısı").Payload.ChildIds.Should().Equal(elif);
        body.Proposals.Single(p => p.Payload.Title == "Can'ın gezisi").Payload.ChildIds.Should().Equal([can], "a child named in the content wins");

        var request = api.Ai.Requests.Last();
        request.Images.Select(i => i.ContentType).Should().Equal("image/jpeg", "image/png", "application/pdf");

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var capture = await db.Captures.SingleAsync(c => c.Id == body.Id);
        capture.Files.Should().HaveCount(3);
        capture.Files.Last().ContentType.Should().Be("application/pdf");
    }

    [Fact]
    public async Task Failed_bundle_retries_with_every_file()
    {
        var (client, familyId, _, _) = await Family();
        api.Ai.Unavailable = true;
        var res = await Send(client, familyId, "Share", files: [([1, 2, 3], "image/jpeg", "a.jpg"), ("%PDF"u8.ToArray(), "application/pdf", "b.pdf")]);
        var failed = (await res.Content.ReadFromJsonAsync<BundleCaptureBody>())!;
        failed.Status.Should().Be("Failed");

        api.Ai.Unavailable = false;
        api.Ai.Respond = _ => Items(Item("Gezi", "yarın"));
        var retry = await client.PostIdempotentAsync($"/api/v1/families/{familyId}/captures/{failed.Id}/retry", null);
        retry.StatusCode.Should().Be(HttpStatusCode.OK);
        api.Ai.Requests.Last().Images.Should().HaveCount(2);
    }

    [Fact]
    public async Task Rejects_unknown_children_and_unsupported_files()
    {
        var (client, familyId, _, _) = await Family();
        (await Send(client, familyId, "Share", "yarın gezi", childIds: [Guid.NewGuid()])).StatusCode.Should().Be(HttpStatusCode.BadRequest);
        (await Send(client, familyId, "Share", files: [([1], "application/zip", "x.zip")])).StatusCode.Should().Be(HttpStatusCode.BadRequest);
        var seven = Enumerable.Range(0, 7).Select(i => (new byte[] { 1 }, "image/jpeg", $"{i}.jpg"));
        (await Send(client, familyId, "Share", files: seven)).StatusCode.Should().Be(HttpStatusCode.BadRequest);
    }

    [Fact]
    public async Task Items_already_in_the_family_come_back_as_skipped_with_their_title()
    {
        var (client, familyId, _, _) = await Family();
        api.Ai.Respond = _ => Items(Item("Müze gezisi", "yarın"));
        var first = (await (await Send(client, familyId, "Share", "yarın müze gezisi")).Content.ReadFromJsonAsync<BundleCaptureBody>())!;
        first.Proposals.Should().ContainSingle();

        api.Ai.Respond = _ => Items(Item("Müze gezisi", "yarın"), Item("Kostüm gösterisi", "yarın"));
        var second = (await (await Send(client, familyId, "Share", "yarın müze gezisi ve kostüm")).Content.ReadFromJsonAsync<BundleCaptureBody>())!;
        second.Proposals.Select(p => p.Payload.Title).Should().Equal("Kostüm gösterisi");
        second.DuplicatesSkipped.Should().Be(1);
        second.Skipped.Should().ContainSingle(s => s.Title == "Müze gezisi" && s.Kind == "CreateEvent" && s.Date != null);
    }

    [Fact]
    public async Task Chat_exports_drop_past_items_and_forget_the_text_after_reading()
    {
        var (client, familyId, elif, _) = await Family();
        api.Ai.Respond = _ => Items(Item("Eski gezi", "3 Ocak 2020"), Item("Veli toplantısı", "yarın"));

        var res = await Send(client, familyId, "ChatExport", "[28.11.2026 09:12] Kişi 1: Yarın veli toplantısı", childIds: [elif]);
        res.StatusCode.Should().Be(HttpStatusCode.Created, await res.Content.ReadAsStringAsync());
        var body = (await res.Content.ReadFromJsonAsync<BundleCaptureBody>())!;
        body.Proposals.Select(p => p.Payload.Title).Should().Equal("Veli toplantısı");
        body.Proposals.Single().Payload.ChildIds.Should().Equal(elif);

        api.Ai.Requests.Last().SystemPrompt.Should().Contain("chat log");

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var capture = await db.Captures.SingleAsync(c => c.Id == body.Id);
        capture.Source.Should().Be(CaptureSource.ChatExport);
        capture.Text.Should().BeNull("other parents' messages are not kept");
    }

    [Fact]
    public void Tagging_clears_the_missing_child_flag_only_for_untagged_items()
    {
        var elif = Guid.NewGuid();
        var drafts = new List<ProposalDraft>
        {
            new(ProposalKind.CreateTask, new ProposalPayload { Title = "a", NeedsInfo = ["child", "date"], ChildIds = [] }),
            new(ProposalKind.CreateTask, new ProposalPayload { Title = "b", ChildIds = [Guid.NewGuid()] }),
        };

        var tagged = CapturesController.TagChildren(drafts, [elif]);
        tagged[0].Payload.EffectiveChildIds.Should().Equal(elif);
        tagged[0].Payload.NeedsInfo.Should().Equal("date");
        tagged[1].Payload.EffectiveChildIds.Should().NotContain(elif);
        CapturesController.TagChildren(drafts, []).Should().BeEquivalentTo(drafts);
    }
}
