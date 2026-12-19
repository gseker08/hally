using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Health;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Health;

public record MeasurementDto(Guid Id, string Kind, decimal Value, decimal? Value2, int? Pulse, string? Timing, DateTimeOffset MeasuredAt,
    Guid? RecordedByUserId, string? RecordedByName, string? Note, bool OutOfRange);

public record MeasurementRangeDto(string Kind, decimal? Min, decimal? Max, decimal? Min2, decimal? Max2);

/// <param name="Items">Newest first.</param>
public record MeasurementsDto(Guid ChildId, IReadOnlyList<MeasurementRangeDto> Ranges, IReadOnlyList<MeasurementDto> Items);

/// <param name="Value">Systolic for blood pressure.</param>
/// <param name="Value2">Diastolic for blood pressure.</param>
public record AddMeasurementRequest(MeasurementKind Kind, decimal Value, decimal? Value2 = null, int? Pulse = null, GlucoseTiming? Timing = null,
    DateTimeOffset? MeasuredAt = null, string? Note = null);

public record SetRangeRequest(decimal? Min, decimal? Max, decimal? Min2 = null, decimal? Max2 = null);

public class AddMeasurementRequestValidator : AbstractValidator<AddMeasurementRequest>
{
    public AddMeasurementRequestValidator()
    {
        RuleFor(x => x.Kind).IsInEnum();
        RuleFor(x => x.Timing).IsInEnum().When(x => x.Timing.HasValue);
        RuleFor(x => x.Note).MaximumLength(200);
    }
}

/// <summary>
/// Readings a family writes down for a person (blood pressure and pulse, blood sugar, weight, fever, oxygen) and the range
/// they entered from the doctor. A reading outside that range is marked orange and tells the other adults; Hally never
/// proposes a range or interprets a value. Caregivers allowed to see health data may read and write readings.
/// </summary>
[ApiController]
[Consents.HealthWrite]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/children/{childId:guid}/measurements")]
public class MeasurementsController(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock) : ControllerBase
{
    [CaregiverAllowed(Health = true)]
    [HttpGet]
    public async Task<MeasurementsDto> List(Guid familyId, Guid childId, [FromQuery] int days = 30, CancellationToken ct = default)
    {
        await EnsurePerson(familyId, childId, ct);
        var since = clock.GetUtcNow().AddDays(-Math.Clamp(days, 1, 365));
        var items = await db.Measurements.AsNoTracking().Where(m => m.ChildId == childId && m.MeasuredAt >= since)
            .OrderByDescending(m => m.MeasuredAt).Take(500).ToListAsync(ct);
        var userIds = items.Select(i => i.RecordedByUserId).OfType<Guid>().Distinct().ToList();
        var names = await db.Users.AsNoTracking().Where(u => userIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        var ranges = await db.MeasurementRanges.AsNoTracking().Where(r => r.ChildId == childId).ToListAsync(ct);
        return new MeasurementsDto(childId,
            ranges.OrderBy(r => r.Kind).Select(ToDto).ToList(),
            items.Select(m => ToDto(m, m.RecordedByUserId is { } u ? names.GetValueOrDefault(u) : null)).ToList());
    }

    [CaregiverAllowed(Health = true)]
    [HttpPost]
    [Idempotent]
    [ProducesResponseType<MeasurementDto>(201)]
    public async Task<IActionResult> Add(Guid familyId, Guid childId, AddMeasurementRequest request, CancellationToken ct)
    {
        var person = await EnsurePerson(familyId, childId, ct);
        var now = clock.GetUtcNow();
        var userId = User.UserId();
        var range = await db.MeasurementRanges.AsNoTracking().FirstOrDefaultAsync(r => r.ChildId == childId && r.Kind == request.Kind, ct);
        var m = new Measurement(familyId, childId, request.Kind, request.Value, request.Value2, request.Pulse, request.Timing,
            request.MeasuredAt ?? now, userId, request.Note, range, now);
        db.Measurements.Add(m);

        var writer = await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => u.DisplayName).FirstAsync(ct);
        await AlertAsync(db, publisher, m, range, person, userId, writer, ct);
        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return StatusCode(201, ToDto(m, writer));
    }

    /// <summary>Removes a reading written by mistake.</summary>
    [CaregiverAllowed(Health = true)]
    [HttpDelete("{measurementId:guid}")]
    public async Task<IActionResult> Delete(Guid familyId, Guid childId, Guid measurementId, CancellationToken ct)
    {
        var m = await db.Measurements.FirstOrDefaultAsync(x => x.Id == measurementId && x.ChildId == childId && x.FamilyId == familyId, ct)
                ?? throw new NotFoundException("measurement.not_found", "Reading not found.");
        db.Measurements.Remove(m);
        await db.SaveChangesAsync(ct);
        return NoContent();
    }

    /// <summary>"Doktorun aralığı": parents enter the limits their doctor gave. Hally never suggests one.</summary>
    [HttpPut("ranges/{kind}")]
    public async Task<MeasurementRangeDto> SetRange(Guid familyId, Guid childId, MeasurementKind kind, SetRangeRequest request, CancellationToken ct)
    {
        await EnsurePerson(familyId, childId, ct);
        var range = await db.MeasurementRanges.FirstOrDefaultAsync(r => r.ChildId == childId && r.Kind == kind, ct);
        if (range is null)
        {
            range = new MeasurementRange(familyId, childId, kind);
            db.MeasurementRanges.Add(range);
        }

        range.Set(request.Min, request.Max, request.Min2, request.Max2);
        await db.SaveChangesAsync(ct);
        return ToDto(range);
    }

    [HttpDelete("ranges/{kind}")]
    public async Task<IActionResult> ClearRange(Guid familyId, Guid childId, MeasurementKind kind, CancellationToken ct)
    {
        await EnsurePerson(familyId, childId, ct);
        await db.MeasurementRanges.Where(r => r.ChildId == childId && r.Kind == kind && r.FamilyId == familyId).ExecuteDeleteAsync(ct);
        return NoContent();
    }

    /// <summary>Outside the family's range: an orange notice to the other adults (caregivers too when they may see
    /// health data). <paramref name="writerId"/> is null when the person wrote it on their own phone (Kolay mod).</summary>
    public static async Task AlertAsync(HallyDbContext db, NotificationPublisher publisher, Measurement m, MeasurementRange? range, Child person,
        Guid? writerId, string writer, CancellationToken ct)
    {
        if (!m.OutOfRange || range is null)
        {
            return;
        }

        var familyId = person.FamilyId;
        var childId = person.Id;
        var others = await db.FamilyMembers.AsNoTracking().WithAccess(m.CreatedAt)
            .Where(fm => fm.FamilyId == familyId && fm.UserId != writerId && (fm.Role != FamilyRole.Caregiver || fm.CanSeeHealth))
            .Join(db.Users.AsNoTracking(), fm => fm.UserId, u => u.Id, (fm, u) => new { u.Id, u.Locale, fm.Role, fm.ChildIds })
            .ToListAsync(ct);
        foreach (var adult in others.Where(o => o.Role != FamilyRole.Caregiver || o.ChildIds.Count == 0 || o.ChildIds.Contains(childId)))
        {
            var kind = Texts.Get(adult.Locale, $"measurement.kind.{m.Kind}");
            var title = Texts.Get(adult.Locale, "measurement.alert.title", ("person", person.FirstName), ("kind", kind), ("value", Format(m)));
            var body = Texts.Get(adult.Locale, "measurement.alert.body", ("range", FormatRange(range)), ("writer", writer.Split(' ')[0]));
            await publisher.AddAsync(adult.Id, familyId, NotificationKind.MeasurementAlert, title, body, null, childId,
                $"measure:{m.Id:N}:{adult.Id:N}", ct);
        }
    }

    public static MeasurementDto ToDto(Measurement m, string? name) =>
        new(m.Id, m.Kind.ToString(), m.Value, m.Value2, m.Pulse, m.Timing?.ToString(), m.MeasuredAt, m.RecordedByUserId, name, m.Note, m.OutOfRange);

    private async Task<Child> EnsurePerson(Guid familyId, Guid childId, CancellationToken ct) =>
        await db.Children.AsNoTracking().FirstOrDefaultAsync(c => c.Id == childId && c.FamilyId == familyId, ct)
        ?? throw new NotFoundException("child.not_found", "Person not found.");

    private static string N(decimal v) => v.ToString("0.#", System.Globalization.CultureInfo.InvariantCulture);

    private static string Format(Measurement m) => m.Value2 is { } d ? $"{N(m.Value)}/{N(d)}" : N(m.Value);

    private static string FormatRange(MeasurementRange r)
    {
        static string Part(decimal? lo, decimal? hi) => (lo, hi) switch
        {
            ({ } a, { } b) => $"{N(a)}–{N(b)}",
            ({ } a, null) => $"≥ {N(a)}",
            (null, { } b) => $"≤ {N(b)}",
            _ => "",
        };
        var second = Part(r.Min2, r.Max2);
        return second.Length == 0 ? Part(r.Min, r.Max) : $"{Part(r.Min, r.Max)} / {second}";
    }


    private static MeasurementRangeDto ToDto(MeasurementRange r) => new(r.Kind.ToString(), r.Min, r.Max, r.Min2, r.Max2);
}
