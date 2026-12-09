using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Proposals;
using Hally.Domain.Capture;
using Hally.Domain.Users;
using Hally.Infrastructure.Ai;
using Hally.Infrastructure.Analytics;
using Hally.Infrastructure.Persistence;
using Hally.Infrastructure.Storage;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Captures;

public record SkippedItemDto(string Kind, string Title, string? Date);

public record CaptureDto(Guid Id, string Source, string Status, string? FailureCode, string? Summary, IReadOnlyList<ProposalDto> Proposals, int DuplicatesSkipped,
    IReadOnlyList<SkippedItemDto>? Skipped = null);

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/captures")]
public class CapturesController(
    HallyDbContext db,
    IDocumentStore store,
    ExtractionService extraction,
    IAnalytics analytics,
    Billing.EntitlementService entitlements,
    TimeProvider clock,
    ILogger<CapturesController> logger) : ControllerBase
{
    public const long MaxFileBytes = 10 * 1024 * 1024;
    public const long MaxTotalBytes = 24 * 1024 * 1024;
    private static readonly string[] FileTypes = ["image/jpeg", "image/png", "image/webp", "image/heic", "application/pdf"];

    /// <summary>Uploads photos/screenshots/PDFs and/or text, runs AI extraction and returns proposals for review.
    /// Nothing is created in tasks or calendar until a proposal is approved. <paramref name="childIds"/> tags every
    /// found item that names no child (the parent picked "for whom" before sending).</summary>
    [HttpPost]
    [Idempotent]
    [Consents.RequiresAiConsent]
    [RequestSizeLimit(MaxTotalBytes + 256 * 1024)]
    [RequestFormLimits(MultipartBodyLengthLimit = MaxTotalBytes + 256 * 1024)]
    [ProducesResponseType<CaptureDto>(201)]
    public async Task<IActionResult> Create(Guid familyId, [FromForm] string? text, [FromForm] CaptureSource source, IFormFile? file,
        [FromForm] List<IFormFile>? files, [FromForm] List<Guid>? childIds, CancellationToken ct)
    {
        var uploads = new List<IFormFile>();
        if (file is not null)
        {
            uploads.Add(file);
        }

        uploads.AddRange(files ?? []);
        if (source == CaptureSource.ChatExport)
        {
            return Problem(statusCode: 400, title: "WhatsApp chat import is no longer supported.", type: "https://hally.app/problems/capture.source_unsupported");
        }

        if (source == CaptureSource.Voice)
        {
            // Spoken to Hally: counts as a message to Hally (the weekly assistant allowance), not as a photo scan.
            await entitlements.EnsureCanAskAsync(familyId, ct);
        }

        if (uploads.Count == 0 && string.IsNullOrWhiteSpace(text))
        {
            return Problem(statusCode: 400, title: "Send a file or text.", type: "https://hally.app/problems/capture.empty");
        }

        if (text?.Length > 20000)
        {
            return Problem(statusCode: 400, title: "Text is too long (max 20000 characters).", type: "https://hally.app/problems/capture.text_too_long");
        }

        if (uploads.Count > Capture.MaxFiles)
        {
            return Problem(statusCode: 400, title: $"Send at most {Capture.MaxFiles} files.", type: "https://hally.app/problems/capture.too_many_files");
        }

        var tags = (childIds ?? []).Distinct().ToList();
        if (tags.Count > 0 && await db.Children.CountAsync(c => c.FamilyId == familyId && tags.Contains(c.Id), ct) != tags.Count)
        {
            return Problem(statusCode: 400, title: "Unknown child.", type: "https://hally.app/problems/capture.child_unknown");
        }

        var images = new List<ImagePart>();
        if (uploads.Count > 0)
        {
            await entitlements.EnsureCanScanAsync(familyId, ct);
            if (uploads.Any(f => f.Length == 0 || f.Length > MaxFileBytes || !FileTypes.Contains(f.ContentType)) || uploads.Sum(f => f.Length) > MaxTotalBytes)
            {
                return Problem(statusCode: 400, title: "Files must be JPEG, PNG, WebP, HEIC images or PDFs, up to 10 MB each.", type: "https://hally.app/problems/capture.file_invalid");
            }

            foreach (var upload in uploads)
            {
                using var ms = new MemoryStream();
                await upload.CopyToAsync(ms, ct);
                images.Add(new ImagePart(ms.ToArray(), upload.ContentType));
            }
        }

        var userId = User.UserId();
        var stored = new List<CaptureFile>();
        foreach (var image in images)
        {
            stored.Add(new CaptureFile(await store.SaveAsync(familyId, image.Content, ct), image.ContentType));
        }

        var first = stored.FirstOrDefault();
        var capture = new Capture(familyId, userId, source, text, first?.StorageKey, first?.ContentType, clock.GetUtcNow());
        foreach (var extra in stored.Skip(1))
        {
            capture.AddFile(extra);
        }

        db.Captures.Add(capture);
        analytics.Track(AnalyticsEvents.CaptureStarted, userId, familyId, new Dictionary<string, object?> { ["source"] = source.ToString(), ["files"] = images.Count });
        await db.SaveChangesAsync(ct);

        return StatusCode(201, await RunExtraction(capture, images, tags, ct));
    }

    [HttpGet("{captureId:guid}")]
    public async Task<ActionResult<CaptureDto>> Get(Guid familyId, Guid captureId, CancellationToken ct)
    {
        var capture = await db.Captures.AsNoTracking().FirstOrDefaultAsync(c => c.Id == captureId && c.FamilyId == familyId, ct)
                      ?? throw new NotFoundException("capture.not_found", "Capture not found.");
        return await ToDto(capture, [], ct);
    }

    /// <summary>Retries extraction for a capture that failed (e.g. AI provider unavailable).</summary>
    [HttpPost("{captureId:guid}/retry")]
    [Idempotent]
    [Consents.RequiresAiConsent]
    public async Task<ActionResult<CaptureDto>> Retry(Guid familyId, Guid captureId, [FromQuery] List<Guid>? childIds, CancellationToken ct)
    {
        var capture = await db.Captures.FirstOrDefaultAsync(c => c.Id == captureId && c.FamilyId == familyId, ct)
                      ?? throw new NotFoundException("capture.not_found", "Capture not found.");
        if (capture.Status != CaptureStatus.Failed)
        {
            return await ToDto(capture, [], ct);
        }

        var images = new List<ImagePart>();
        foreach (var file in capture.Files)
        {
            if (await store.ReadAsync(file.StorageKey, ct) is { } bytes)
            {
                images.Add(new ImagePart(bytes, file.ContentType));
            }
        }

        var tags = (childIds ?? []).Distinct().ToList();
        if (tags.Count > 0 && await db.Children.CountAsync(c => c.FamilyId == familyId && tags.Contains(c.Id), ct) != tags.Count)
        {
            tags = [];
        }

        return await RunExtraction(capture, images, tags, ct);
    }

    private async Task<CaptureDto> RunExtraction(Capture capture, IReadOnlyList<ImagePart> images, IReadOnlyList<Guid> childIds, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var family = await db.Families.AsNoTracking().FirstAsync(f => f.Id == capture.FamilyId, ct);
        var children = await db.Children.AsNoTracking().Where(c => c.FamilyId == capture.FamilyId).ToListAsync(ct);
        var locale = await db.Users.Where(u => u.Id == capture.CreatedByUserId).Select(u => u.Locale).FirstOrDefaultAsync(ct) ?? Locales.Turkish;
        var context = FamilyContextFactory.Create(family, children, locale, now);

        ExtractionResult result;
        try
        {
            result = await extraction.ExtractAsync(context, capture.Text, images, ct);
        }
        catch (AiUnavailableException ex)
        {
            logger.LogWarning(ex, "Extraction failed for capture {CaptureId}", capture.Id);
            capture.MarkFailed("ai.unavailable");
            await db.SaveChangesAsync(ct);
            return await ToDto(capture, [], ct);
        }

        var drafts = TagChildren(result.Drafts, childIds);
        // Duplicate prevention across captures: skip items already pending or approved in this family.
        var fingerprints = drafts.Select(d => ProposalPayload.FingerprintOf(d.Kind, d.Payload.Title, d.Payload.Date)).ToList();
        var existing = await db.Proposals.AsNoTracking()
            .Where(p => p.FamilyId == capture.FamilyId && fingerprints.Contains(p.Fingerprint)
                        && (p.Status == ProposalStatus.Approved || (p.Status == ProposalStatus.Pending && p.ExpiresAt > now)))
            .Select(p => p.Fingerprint).ToListAsync(ct);

        var skipped = new List<SkippedItemDto>();
        var order = 0;
        foreach (var (draft, fingerprint) in drafts.Zip(fingerprints))
        {
            if (existing.Contains(fingerprint))
            {
                skipped.Add(new SkippedItemDto(draft.Kind.ToString(), draft.Payload.Title, draft.Payload.Date));
                continue;
            }

            db.Proposals.Add(new Proposal(capture.FamilyId, capture.Id, draft.Kind, draft.Payload.ToJson(), fingerprint, now.AddTicks(order++)));
        }

        capture.MarkExtracted(result.Summary);

        analytics.Track(AnalyticsEvents.DocumentScanned, capture.CreatedByUserId, capture.FamilyId,
            new Dictionary<string, object?> { ["type"] = images.Count == 0 ? "text" : images.Any(i => i.IsPdf) ? "pdf" : "image" });
        analytics.Track(AnalyticsEvents.ProposalShown, capture.CreatedByUserId, capture.FamilyId,
            new Dictionary<string, object?> { ["count"] = drafts.Count - skipped.Count });
        await db.SaveChangesAsync(ct);
        return await ToDto(capture, skipped, ct);
    }

    /// <summary>Items that name no child get the children the parent picked; a child named in the content wins.</summary>
    public static List<ProposalDraft> TagChildren(IReadOnlyList<ProposalDraft> drafts, IReadOnlyList<Guid> childIds)
    {
        if (childIds.Count == 0)
        {
            return drafts.ToList();
        }

        return drafts.Select(d => d.Payload.EffectiveChildIds.Count > 0
            ? d
            : d with { Payload = d.Payload.WithChildren(childIds.ToList()) with { NeedsInfo = d.Payload.NeedsInfo.Where(n => n != "child").ToList() } }).ToList();
    }

    private async Task<CaptureDto> ToDto(Capture capture, IReadOnlyList<SkippedItemDto> skipped, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var proposals = await db.Proposals.AsNoTracking().Where(p => p.CaptureId == capture.Id).OrderBy(p => p.CreatedAt).ToListAsync(ct);
        return new CaptureDto(capture.Id, capture.Source.ToString(), capture.Status.ToString(), capture.FailureCode, capture.Summary,
            proposals.Select(p => ProposalsController.ToDto(p, now, new Dictionary<Guid, CaptureSource> { [capture.Id] = capture.Source })).ToList(), skipped.Count, skipped);
    }
}
