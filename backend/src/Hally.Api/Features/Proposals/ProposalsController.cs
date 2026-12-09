using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Domain.Capture;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Proposals;

/// <param name="Source">Where the suggestion came from: the capture's source (Camera, Gallery, Text, Voice…), "Assistant" for chat,
/// or null when unknown. Shown as the label on Today's suggestion shelf.</param>
public record ProposalDto(Guid Id, Guid? CaptureId, string Kind, string Status, ProposalPayload Payload, DateTimeOffset ExpiresAt, Guid? ResultEntityId,
    string? Source = null, DateTimeOffset? CreatedAt = null);

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/proposals")]
public class ProposalsController(HallyDbContext db, ProposalEngine engine, TimeProvider clock) : ControllerBase
{
    [HttpGet]
    public async Task<ActionResult<IReadOnlyList<ProposalDto>>> List(Guid familyId, [FromQuery] string? status, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var query = db.Proposals.AsNoTracking().Where(p => p.FamilyId == familyId);
        if (string.Equals(status, "pending", StringComparison.OrdinalIgnoreCase))
        {
            query = query.Where(p => p.Status == ProposalStatus.Pending && p.ExpiresAt > now);
        }

        var items = await query.OrderByDescending(p => p.CreatedAt).Take(100).ToListAsync(ct);
        var sources = await SourcesAsync(db, items, ct);
        return items.Select(p => ToDto(p, now, sources)).ToList();
    }

    [HttpPost("{proposalId:guid}/approve")]
    [Idempotent]
    public async Task<ActionResult<ApprovalResult>> Approve(Guid familyId, Guid proposalId, [FromBody] ProposalEdits? edits, CancellationToken ct) =>
        Ok(await engine.ApproveAsync(familyId, proposalId, User.UserId(), edits, ct));

    [HttpPost("{proposalId:guid}/reject")]
    [Idempotent]
    public async Task<IActionResult> Reject(Guid familyId, Guid proposalId, CancellationToken ct)
    {
        await engine.RejectAsync(familyId, proposalId, User.UserId(), ct);
        return Ok(new { proposalId, status = "Rejected" });
    }

    public static ProposalDto ToDto(Proposal p, DateTimeOffset now, IReadOnlyDictionary<Guid, CaptureSource>? sources = null) =>
        new(p.Id, p.CaptureId, p.Kind.ToString(), p.StatusAt(now).ToString(), ProposalPayload.FromJson(p.Payload), p.ExpiresAt, p.ResultEntityId,
            p.CaptureId is { } c ? (sources is not null && sources.TryGetValue(c, out var s) ? s.ToString() : null) : "Assistant",
            p.CreatedAt);

    /// <summary>The capture source of each proposal that came from a capture, in one query.</summary>
    public static async Task<IReadOnlyDictionary<Guid, CaptureSource>> SourcesAsync(HallyDbContext db, IEnumerable<Proposal> proposals, CancellationToken ct)
    {
        var ids = proposals.Where(p => p.CaptureId != null).Select(p => p.CaptureId!.Value).Distinct().ToList();
        if (ids.Count == 0) return new Dictionary<Guid, CaptureSource>();
        return await db.Captures.AsNoTracking().Where(c => ids.Contains(c.Id)).ToDictionaryAsync(c => c.Id, c => c.Source, ct);
    }
}
