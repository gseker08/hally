using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Events;
using Hally.Api.Features.Proposals;
using Hally.Domain.Capture;
using Hally.Domain.Common;
using Hally.Domain.Planning;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Summary;

public record AdultShareDto(string FirstName, int Completed);
public record ChildCountDto(string FirstName, int Items);

/// <param name="Children">Only filled when <c>includeChildNames=true</c>; child names never appear otherwise.</param>
/// <param name="BestDay">The day (yyyy-MM-dd, family time) with the most finished tasks; null when none were finished.</param>
/// <param name="TopKind">What the family did most this week: Tasks, Shopping (items bought) or Events; null on an empty week.</param>
public record WeeklySummaryDto(string WeekStart, string WeekEnd, int TasksCompleted, int EventsCount, int AiActionsApproved,
    int HelperCompleted, IReadOnlyList<AdultShareDto> Adults, IReadOnlyList<ChildCountDto> Children, string? BestDay = null, string? TopKind = null);

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[CaregiverAllowed]
[Route("api/v1/families/{familyId:guid}/weekly-summary")]
public class WeeklySummaryController(HallyDbContext db, TimeProvider clock) : ControllerBase
{
    /// <summary>The family's week (Monday-Sunday, family time zone). <paramref name="offset"/> 0 = this week, -1 = last week.</summary>
    [HttpGet]
    public async Task<ActionResult<WeeklySummaryDto>> Get(Guid familyId, [FromQuery] int offset = 0, [FromQuery] bool includeChildNames = false, CancellationToken ct = default) =>
        await Build(familyId, Math.Clamp(offset, -8, 0), includeChildNames, ct);

    /// <summary>The same week as a shareable 1080×1350 PNG card.</summary>
    [HttpGet("card.png")]
    [Produces("image/png")]
    public async Task<IActionResult> Card(Guid familyId, [FromQuery] int offset = 0, [FromQuery] bool includeChildNames = false, CancellationToken ct = default)
    {
        var summary = await Build(familyId, Math.Clamp(offset, -8, 0), includeChildNames, ct);
        var locale = await db.Users.AsNoTracking().Where(u => u.Id == User.UserId()).Select(u => u.Locale).FirstAsync(ct);
        var family = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.Name).FirstAsync(ct);
        Response.Headers.CacheControl = "private, no-store";
        return File(SummaryCard.Render(summary, family, locale), "image/png");
    }

    private async Task<WeeklySummaryDto> Build(Guid familyId, int offset, bool includeChildNames, CancellationToken ct)
    {
        var family = await db.Families.AsNoTracking().Include(f => f.Members).Include(f => f.Children).FirstAsync(f => f.Id == familyId, ct);
        var zone = TimeZoneInfo.FindSystemTimeZoneById(family.TimeZoneId);
        var today = DateOnly.FromDateTime(FamilyTimeZone.ToFamilyTime(clock.GetUtcNow(), family.TimeZoneId).DateTime);
        var monday = today.AddDays(-(((int)today.DayOfWeek + 6) % 7) + 7 * offset);
        var start = ProposalEngine.ToUtc(monday.ToString("yyyy-MM-dd"), null, zone)!.Value;
        var end = ProposalEngine.ToUtc(monday.AddDays(7).ToString("yyyy-MM-dd"), null, zone)!.Value;

        // A caregiver's card covers only the children they look after (and whole-family items).
        var access = HttpContext.Access();
        var done = (await db.Tasks.AsNoTracking()
            .Where(t => t.FamilyId == familyId && t.State == TaskState.Done && t.CompletedAt >= start && t.CompletedAt < end)
            .Select(t => new { t.CompletedByUserId, t.CompletedByHelper, t.ChildIds, t.AssigneeUserId, t.CompletedAt }).ToListAsync(ct))
            .Where(t => access.SeesTask(t.ChildIds, t.AssigneeUserId, User.UserId())).ToList();
        var events = (await db.EventsInRangeAsync(familyId, start, end, family.TimeZoneId, ct))
            .Where(e => e.StartsAt >= start && access.SeesTagged(e.ChildIds)).Select(e => e.ChildIds).ToList();
        var approved = await db.Proposals.AsNoTracking()
            .CountAsync(p => p.FamilyId == familyId && p.Status == ProposalStatus.Approved && p.DecidedAt >= start && p.DecidedAt < end, ct);

        var memberIds = family.Members.Select(m => m.UserId).ToList();
        var names = await db.Users.AsNoTracking().Where(u => memberIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        var adults = memberIds
            .Select(id => new AdultShareDto(FirstName(names.GetValueOrDefault(id, "")), done.Count(t => t.CompletedByUserId == id)))
            .OrderByDescending(a => a.Completed).ToList();
        var children = includeChildNames
            ? family.Children.Where(c => access.SeesChild(c.Id)).Select(c => new ChildCountDto(c.FirstName, done.Count(t => t.ChildIds.Contains(c.Id)) + events.Count(e => e.Contains(c.Id))))
                .Where(c => c.Items > 0).OrderByDescending(c => c.Items).ToList()
            : [];

        // The celebration's micro stats: only what the week really holds, never a comparison.
        var bestDay = done.Count == 0
            ? null
            : done.GroupBy(t => DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(t.CompletedAt!.Value, zone).DateTime))
                .OrderByDescending(g => g.Count()).ThenBy(g => g.Key).First().Key.ToString("yyyy-MM-dd");
        // The shopping list is the parents' and the family's; a caregiver's card leaves it out.
        var bought = access.ChildScope is null
            ? await db.ShoppingItems.AsNoTracking().CountAsync(i => i.FamilyId == familyId && i.CheckedAt >= start && i.CheckedAt < end, ct)
            : 0;
        var topKind = new[] { ("Tasks", done.Count), ("Shopping", bought), ("Events", events.Count) }
            .Where(k => k.Item2 > 0).OrderByDescending(k => k.Item2).Select(k => k.Item1).FirstOrDefault();

        return new WeeklySummaryDto(monday.ToString("yyyy-MM-dd"), monday.AddDays(6).ToString("yyyy-MM-dd"), done.Count, events.Count, approved,
            done.Count(t => t.CompletedByHelper), adults, children, bestDay, topKind);
    }

    private static string FirstName(string displayName) => displayName.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? "";
}
