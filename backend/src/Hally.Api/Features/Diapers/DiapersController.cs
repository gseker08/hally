using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Feeding;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Diapers;

public record DiaperEntryDto(Guid Id, Guid ChildId, string Kind, DateTimeOffset At, string? Note, string? ByName);

/// <param name="Last">The latest change.</param>
public record ChildDiaperStatusDto(Guid ChildId, DiaperEntryDto? Last, int Today, int WetToday, int DirtyToday);

/// <summary>Family-local calendar day totals ("Both" counts as wet and dirty).</summary>
public record DiaperDayDto(DateOnly Date, int Changes, int Wet, int Dirty);

public record ChildDiaperHistoryDto(Guid ChildId, IReadOnlyList<DiaperDayDto> Days, IReadOnlyList<DiaperEntryDto> Entries);

/// <param name="At">Defaults to now.</param>
public record AddDiaperRequest(DiaperKind Kind, DateTimeOffset? At = null, string? Note = null);

public class AddDiaperRequestValidator : AbstractValidator<AddDiaperRequest>
{
    public AddDiaperRequestValidator()
    {
        RuleFor(x => x.Kind).IsInEnum();
        RuleFor(x => x.Note).MaximumLength(200);
    }
}

/// <summary>
/// "Bez": diaper changes per child, by either parent or a caregiver who looks after the child. Counts and the last change
/// only; Hally sets no target and gives no advice.
/// </summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[CaregiverAllowed]
[Route("api/v1/families/{familyId:guid}")]
public class DiapersController(HallyDbContext db, TimeProvider clock) : ControllerBase
{
    [HttpGet("diapers")]
    public async Task<IReadOnlyList<ChildDiaperStatusDto>> Status(Guid familyId, CancellationToken ct)
    {
        var tz = await TimeZone(familyId, ct);
        var children = await db.Children.AsNoTracking().Where(c => c.FamilyId == familyId && c.Kind == CareKind.Child).OrderBy(c => c.CreatedAt)
            .Select(c => c.Id).ToListAsync(ct);
        var result = new List<ChildDiaperStatusDto>();
        foreach (var childId in children.Where(HttpContext.Access().SeesChild))
        {
            result.Add(await StatusAsync(childId, tz, ct));
        }

        return result;
    }

    /// <summary>The last <paramref name="days"/> family-local days, oldest first, and their changes, newest first.</summary>
    [HttpGet("children/{childId:guid}/diapers")]
    public async Task<ChildDiaperHistoryDto> History(Guid familyId, Guid childId, [FromQuery] int days = 3, CancellationToken ct = default)
    {
        await EnsureChild(familyId, childId, ct);
        days = Math.Clamp(days, 1, 14);
        var tz = await TimeZone(familyId, ct);
        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), tz);
        var first = today.AddDays(-(days - 1));
        var from = FamilyTimeZone.StartOfDay(first, tz);
        var entries = await db.DiaperEntries.AsNoTracking().Where(e => e.ChildId == childId && e.At >= from).OrderByDescending(e => e.At).ToListAsync(ct);
        var names = await Names(entries, ct);
        var dayList = Enumerable.Range(0, days).Select(i => first.AddDays(i)).Select(d =>
        {
            var on = entries.Where(e => FamilyTimeZone.LocalDate(e.At, tz) == d).ToList();
            return new DiaperDayDto(d, on.Count, on.Count(IsWet), on.Count(IsDirty));
        }).ToList();
        return new ChildDiaperHistoryDto(childId, dayList, entries.Select(e => Dto(e, names)).ToList());
    }

    [HttpPost("children/{childId:guid}/diapers")]
    [ProducesResponseType<ChildDiaperStatusDto>(201)]
    public async Task<IActionResult> Add(Guid familyId, Guid childId, AddDiaperRequest request, CancellationToken ct)
    {
        await EnsureChild(familyId, childId, ct);
        var now = clock.GetUtcNow();
        db.DiaperEntries.Add(new DiaperEntry(familyId, childId, User.UserId(), request.Kind, request.At ?? now, request.Note, now));
        await db.SaveChangesAsync(ct);
        return StatusCode(201, await StatusAsync(childId, await TimeZone(familyId, ct), ct));
    }

    [HttpDelete("children/{childId:guid}/diapers/{entryId:guid}")]
    public async Task<ChildDiaperStatusDto> Delete(Guid familyId, Guid childId, Guid entryId, CancellationToken ct)
    {
        await EnsureChild(familyId, childId, ct);
        var entry = await db.DiaperEntries.FirstOrDefaultAsync(e => e.Id == entryId && e.ChildId == childId && e.FamilyId == familyId, ct)
                    ?? throw new NotFoundException("diaper.not_found", "Diaper change not found.");
        db.DiaperEntries.Remove(entry);
        await db.SaveChangesAsync(ct);
        return await StatusAsync(childId, await TimeZone(familyId, ct), ct);
    }

    private static bool IsWet(DiaperEntry e) => e.Kind is DiaperKind.Wet or DiaperKind.Both;

    private static bool IsDirty(DiaperEntry e) => e.Kind is DiaperKind.Dirty or DiaperKind.Both;

    private async Task<ChildDiaperStatusDto> StatusAsync(Guid childId, string tz, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var dayStart = FamilyTimeZone.StartOfDay(FamilyTimeZone.LocalDate(now, tz), tz);
        var last = await db.DiaperEntries.AsNoTracking().Where(e => e.ChildId == childId && e.At <= now).OrderByDescending(e => e.At).FirstOrDefaultAsync(ct);
        var today = await db.DiaperEntries.AsNoTracking().Where(e => e.ChildId == childId && e.At >= dayStart && e.At <= now).ToListAsync(ct);
        var names = await Names(last is null ? [] : [last], ct);
        return new ChildDiaperStatusDto(childId, last is null ? null : Dto(last, names), today.Count, today.Count(IsWet), today.Count(IsDirty));
    }

    private Task<string> TimeZone(Guid familyId, CancellationToken ct) =>
        db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);

    private async Task<Dictionary<Guid, string>> Names(IEnumerable<DiaperEntry> entries, CancellationToken ct)
    {
        var ids = entries.Select(e => e.ByUserId).OfType<Guid>().Distinct().ToList();
        return await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
    }

    private static DiaperEntryDto Dto(DiaperEntry e, Dictionary<Guid, string> names) =>
        new(e.Id, e.ChildId, e.Kind.ToString(), e.At, e.Note, e.ByUserId is { } u ? names.GetValueOrDefault(u) : null);

    /// <summary>Only children (not "Yakınım"), and for a caregiver only the children they look after.</summary>
    private async Task EnsureChild(Guid familyId, Guid childId, CancellationToken ct)
    {
        if (!await db.Children.AnyAsync(c => c.FamilyId == familyId && c.Id == childId && c.Kind == CareKind.Child, ct) || !HttpContext.Access().SeesChild(childId))
        {
            throw new NotFoundException("child.not_found", "Child not found.");
        }
    }
}
