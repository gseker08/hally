using System.Data;
using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Medications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Health;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Elder;

/// <param name="Time">"HH:mm" in the family's time; null turns the daily check-in off.</param>
public record CheckInTimeRequest(string? Time);

public record HelpRequest(double? Latitude = null, double? Longitude = null, double? Accuracy = null, int? Battery = null);

/// <summary>One medicine on the Kolay mod home: today's planned times and which are taken.</summary>
public record EasyMedicationDto(Guid Id, string Name, string? Dose, List<SlotDto> Today);

/// <param name="CheckedIn">Already said "İyiyim" today (or a family member wrote "Konuştum, iyi").</param>
/// <param name="Help">The last help call of the past two hours, so the screen can show "Güler ilgileniyor".</param>
/// <param name="Consent">"given", "pending" (show the "Sağlık bilgilerin tutulsun mu?" screen), "declined" or "none".</param>
/// <param name="Mood">Today's "Bugün nasılsın?" answer: Good, Okay or Unwell; null before answering.</param>
/// <param name="RelationOfUserId">The family member the person is related to ("Kızım Güler"): the first one "İyi değilim" offers to call.</param>
public record EasyHomeDto(Guid PersonId, string FirstName, string? CheckInBy, bool CheckedIn, List<EasyMedicationDto> Medications,
    HelpCallDto? Help, string Consent = "given", string? AskedBy = null, string? Mood = null, IReadOnlyList<string>? MoodReasons = null,
    DateTimeOffset? MoodAt = null, Guid? RelationOfUserId = null, bool Paused = false);

/// <param name="Mood">Good ("İyiyim"), Okay ("Eh işte") or Unwell ("İyi değilim").</param>
/// <param name="Reasons">After "İyi değilim", optional: Pain, Tired, Down, Lonely.</param>
public record EasyMoodRequest(string Mood, IReadOnlyList<string>? Reasons = null);

public record EasyMoodDto(string Mood, IReadOnlyList<string> Reasons, DateTimeOffset At);

public class CheckInTimeRequestValidator : AbstractValidator<CheckInTimeRequest>
{
    public CheckInTimeRequestValidator() => RuleFor(x => x.Time).Matches("^([01][0-9]|2[0-3]):[0-5][0-9]$").When(x => x.Time is not null);
}

public class HelpRequestValidator : AbstractValidator<HelpRequest>
{
    public HelpRequestValidator()
    {
        RuleFor(x => x.Latitude).InclusiveBetween(-90, 90).When(x => x.Latitude.HasValue);
        RuleFor(x => x.Longitude).InclusiveBetween(-180, 180).When(x => x.Longitude.HasValue);
        RuleFor(x => x).Must(x => x.Latitude.HasValue == x.Longitude.HasValue).WithMessage("Latitude and longitude go together.");
        RuleFor(x => x.Accuracy).GreaterThanOrEqualTo(0).When(x => x.Accuracy.HasValue);
        RuleFor(x => x.Battery).InclusiveBetween(0, 100).When(x => x.Battery.HasValue);
    }
}

/// <summary>
/// Kolay mod: the relative's own phone, paired with a code like a child's phone but without any lock or filter.
/// Big buttons only: "İyiyim", "Aldım" for planned medicines, call a family member (child-mode calls), and "Yardım".
/// </summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.Policy)]
[Route("api/v1/elder")]
public class EasyModeController(HallyDbContext db, ElderCareService care, MedicationService medications, Notifications.NotificationPublisher publisher,
    TimeProvider clock) : ControllerBase
{
    [HttpGet("home")]
    public async Task<EasyHomeDto> Home(CancellationToken ct)
    {
        var person = await PersonAsync(ct);
        var status = (await care.StatusAsync(person.FamilyId, id => id == person.Id, ct)).Single();
        var meds = await db.Medications.AsNoTracking()
            .Where(m => m.ChildId == person.Id && m.Active && m.ScheduleTimes != null).OrderBy(m => m.CreatedAt).ToListAsync(ct);
        var list = new List<EasyMedicationDto>();
        foreach (var m in meds)
        {
            var dto = await medications.ToDtoAsync(m, ct);
            list.Add(new EasyMedicationDto(m.Id, m.Name, m.Dose, dto.Today ?? []));
        }

        // Calling family members uses the child-mode call endpoints (api/v1/child/calls).
        return new EasyHomeDto(person.Id, person.FirstName, status.CheckInBy, status.CheckedInAt is not null, list, status.ActiveHelp,
            Consents.MyConsentsController.StateOf(person),
            person.RelationOf is { } by ? await db.Users.AsNoTracking().Where(u => u.Id == by).Select(u => u.DisplayName).FirstOrDefaultAsync(ct) : null,
            status.Mood, status.MoodReasons, status.MoodAt, person.RelationOf, person.Paused);
    }

    /// <summary>"Bugün nasılsın?": İyiyim / Eh işte / İyi değilim. Also today's "İyiyim" check-in. A mood is health data, so it
    /// needs the person's consent like medicines and readings.</summary>
    [HttpPost("mood")]
    public async Task<EasyMoodDto> SetMood(EasyMoodRequest request, CancellationToken ct)
    {
        var person = await ActivePersonAsync(ct);
        Consents.HealthConsentGuard.Ensure(person);
        var mood = Features.Mood.ChildMoodController.Parse<Hally.Domain.Mood.Mood>(request.Mood, "mood.invalid");
        var reasons = (request.Reasons ?? []).Select(r => Features.Mood.ChildMoodController.Parse<Hally.Domain.Mood.MoodReason>(r, "mood.reason_invalid")).ToList();
        var check = await care.SetMoodAsync(person, mood, reasons, ct);
        return new EasyMoodDto(check.Mood.ToString(), check.Reasons.Select(r => r.ToString()).ToList(), check.AnsweredAt ?? check.CreatedAt);
    }

    /// <summary>"İyiyim". Pressing it again the same day changes nothing.</summary>
    [HttpPost("checkin")]
    public async Task<IActionResult> CheckIn(CancellationToken ct)
    {
        await care.CheckInAsync(await ActivePersonAsync(ct), null, ct);
        return NoContent();
    }

    /// <summary>"Aldım" for the planned time closest to now. 409 with <c>code</c>, so a dose is never recorded twice:
    /// <c>elder.already_taken</c> (that time is already marked, by the person or a family member), <c>elder.no_slot</c>
    /// (no planned time from 3 hours before to 6 hours after now) or <c>elder.too_soon</c> (the spacing rule).</summary>
    [HttpPost("medications/{medicationId:guid}/taken")]
    public async Task<IActionResult> Taken(Guid medicationId, CancellationToken ct)
    {
        var person = await ActivePersonAsync(ct);
        Consents.HealthConsentGuard.Ensure(person);
        var now = clock.GetUtcNow();
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.ReadCommitted, ct);
        var med = await db.Medications.FromSqlInterpolated($"SELECT * FROM medications WHERE id = {medicationId} AND child_id = {person.Id} FOR UPDATE")
                      .FirstOrDefaultAsync(ct)
                  ?? throw new NotFoundException("medication.not_found", "Medication not found.");
        var slot = await medications.SlotForAsync(med, now, ct);
        var recent = await medications.RecentDosesAsync(med.Id, now, ct);
        if (slot is null || med.Check(recent, now) is not null)
        {
            await tx.RollbackAsync(ct);
            // The phone says which: a time already marked, no planned time near now (more than 6 hours late), or the
            // last dose was too recent for the family's spacing rule.
            var code = slot is not null ? "elder.too_soon"
                : await medications.AnySlotMarkedNearAsync(med, now, ct) ? "elder.already_taken" : "elder.no_slot";
            return Conflict(new { code });
        }

        var dose = new MedicationDose(med, null, now, null, false, now, slot);
        db.MedicationDoses.Add(dose);
        med.TakeFromStock();
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        await medications.AnnounceAsync(person.FamilyId, med.Id, ct);
        await medications.PushDoseGivenAsync(med, dose, null, ct);
        return NoContent();
    }

    /// <summary>"Tansiyon yaz": the person writes their own reading. Out of the family's range, everyone gets the orange
    /// notice. Readings are written as "now"; the family can delete a mistake.</summary>
    [HttpPost("measurements")]
    [ProducesResponseType<Health.MeasurementDto>(201)]
    public async Task<IActionResult> Measure(Health.AddMeasurementRequest request, CancellationToken ct)
    {
        var person = await ActivePersonAsync(ct);
        Consents.HealthConsentGuard.Ensure(person);
        var now = clock.GetUtcNow();
        var range = await db.MeasurementRanges.AsNoTracking().FirstOrDefaultAsync(r => r.ChildId == person.Id && r.Kind == request.Kind, ct);
        var m = new Measurement(person.FamilyId, person.Id, request.Kind, request.Value, request.Value2, request.Pulse, request.Timing, now, null,
            request.Note, range, now);
        db.Measurements.Add(m);
        await Health.MeasurementsController.AlertAsync(db, publisher, m, range, person, null, person.FirstName, ct);
        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return StatusCode(201, Health.MeasurementsController.ToDto(m, null));
    }

    /// <summary>"Yardım" (held for three seconds on the phone). Rings every family member's phone with the location.
    /// A retry within two minutes returns the open call instead of ringing again.</summary>
    [HttpPost("help")]
    public async Task<HelpCallDto> Help(HelpRequest request, CancellationToken ct)
    {
        var person = await ActivePersonAsync(ct);
        var call = await care.RaiseHelpAsync(person, request.Latitude, request.Longitude, request.Accuracy, request.Battery, ct);
        return await care.ToDtoAsync(call, ct);
    }

    /// <summary>The relative's own actions; none while the family has paused the profile ("Hally şu an kapalı").</summary>
    private async Task<Child> ActivePersonAsync(CancellationToken ct)
    {
        var person = await PersonAsync(ct);
        if (person.Paused)
        {
            throw new DomainException("elder.paused", "The family has paused Hally for this person.");
        }

        return person;
    }

    private async Task<Child> PersonAsync(CancellationToken ct)
    {
        var person = await db.Children.AsNoTracking().FirstAsync(c => c.Id == User.ChildId() && c.FamilyId == User.ChildFamilyId(), ct);
        if (!person.IsElder)
        {
            throw new ForbiddenException("elder.only", "Kolay mod is for a relative's phone.");
        }

        return person;
    }
}

/// <summary>The family's side: today's check-ins, "Konuştum, iyi", the check-in time, and taking a help call.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}")]
public class ElderCareController(HallyDbContext db, ElderCareService care) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet("elder-status")]
    public Task<List<ElderStatusDto>> Status(Guid familyId, CancellationToken ct) =>
        care.StatusAsync(familyId, HttpContext.Access().SeesChild, ct, HttpContext.Access().SeesHealth);

    [HttpPut("children/{childId:guid}/check-in-time")]
    public async Task<IActionResult> SetTime(Guid familyId, Guid childId, CheckInTimeRequest request, CancellationToken ct)
    {
        var person = await db.Children.FirstOrDefaultAsync(c => c.Id == childId && c.FamilyId == familyId, ct)
                     ?? throw new NotFoundException("child.not_found", "Person not found.");
        person.SetCheckInBy(request.Time is null ? null : TimeOnly.ParseExact(request.Time, "HH:mm"));
        await db.SaveChangesAsync(ct);
        return NoContent();
    }

    /// <summary>"Konuştum, iyi": a family member talked to the person, so nobody is told they did not check in.</summary>
    [CaregiverAllowed]
    [HttpPost("children/{childId:guid}/check-in")]
    public async Task<IActionResult> CheckIn(Guid familyId, Guid childId, CancellationToken ct)
    {
        var person = await db.Children.AsNoTracking().FirstOrDefaultAsync(c => c.Id == childId && c.FamilyId == familyId && c.Kind == CareKind.Elder, ct)
                     ?? throw new NotFoundException("child.not_found", "Person not found.");
        await care.CheckInAsync(person, User.UserId(), ct);
        return NoContent();
    }

    [CaregiverAllowed]
    [HttpGet("help-calls/{helpId:guid}")]
    public async Task<HelpCallDto> Get(Guid familyId, Guid helpId, CancellationToken ct)
    {
        var call = await db.HelpCalls.AsNoTracking().FirstOrDefaultAsync(h => h.Id == helpId && h.FamilyId == familyId, ct);
        if (call is null || !HttpContext.Access().SeesChild(call.ChildId))
        {
            throw new NotFoundException("help.not_found", "Help call not found.");
        }

        return await care.ToDtoAsync(call, ct);
    }

    /// <summary>"Ben ilgileniyorum". The first one wins; later presses return the call as it is.</summary>
    [CaregiverAllowed]
    [HttpPost("help-calls/{helpId:guid}/handle")]
    public async Task<HelpCallDto> Handle(Guid familyId, Guid helpId, CancellationToken ct)
    {
        var call = await db.HelpCalls.AsNoTracking().FirstOrDefaultAsync(h => h.Id == helpId && h.FamilyId == familyId, ct);
        if (call is null || !HttpContext.Access().SeesChild(call.ChildId))
        {
            throw new NotFoundException("help.not_found", "Help call not found.");
        }

        return await care.ToDtoAsync(await care.HandleAsync(familyId, helpId, User.UserId(), ct), ct);
    }
}
