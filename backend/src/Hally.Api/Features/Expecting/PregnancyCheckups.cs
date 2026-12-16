using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Events;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Expecting;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Expecting;

public record PregnancyCheckupQuestionDto(Guid Id, string Text, bool Done);

/// <param name="Kind"><c>Routine</c>, <c>Ultrasound</c>, <c>Test</c> or <c>Other</c>.</param>
/// <param name="RemindMinutes">Minutes before: 1440 (1 gün), 120, 60, 0 (başladığında).</param>
/// <param name="DriverUserId">"Ben götürürüm": who takes her.</param>
public record PregnancyCheckupDto(
    Guid Id,
    string Kind,
    string Title,
    DateTimeOffset At,
    string? Doctor,
    string? Place,
    IReadOnlyList<int> RemindMinutes,
    Guid? DriverUserId,
    string? Result,
    IReadOnlyList<PregnancyCheckupQuestionDto> Questions,
    Guid CreatedByUserId);

public record SavePregnancyCheckupRequest(string Kind, string Title, DateTimeOffset At, string? Doctor = null, string? Place = null,
    IReadOnlyList<int>? RemindMinutes = null);

public record PregnancyCheckupResultRequest(string? Result);

public record AddCheckupQuestionRequest(string Text);

public record UpdateCheckupQuestionRequest(bool Done);

/// <summary>
/// "Kontroller ve testler": for the pregnant person and those who see everything (a partner); for anyone else the
/// check-ups do not exist (404). Hally only keeps the dates the family writes, reminds and asks who takes her; it
/// never proposes tests or a schedule. Nothing goes to the audit log, like the pregnancy itself.
/// </summary>
public class PregnancyCheckupService(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock)
{
    /// <summary>A check-up may be written down up to a year back (to keep a result) and ten months ahead.</summary>
    private static readonly TimeSpan MaxPast = TimeSpan.FromDays(365);
    private static readonly TimeSpan MaxAhead = TimeSpan.FromDays(300);

    public async Task<IReadOnlyList<PregnancyCheckupDto>> ListAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        await FindFullAsync(familyId, id, userId, ct);
        var checkups = await db.PregnancyCheckups.AsNoTracking().Where(c => c.PregnancyId == id).OrderBy(c => c.At).ToListAsync(ct);
        var ids = checkups.Select(c => c.Id).ToList();
        var questions = (await db.PregnancyCheckupQuestions.AsNoTracking().Where(q => ids.Contains(q.CheckupId)).OrderBy(q => q.CreatedAt).ToListAsync(ct))
            .ToLookup(q => q.CheckupId);
        return checkups.Select(c => ToDto(c, questions[c.Id])).ToList();
    }

    public async Task<PregnancyCheckupDto> CreateAsync(Guid familyId, Guid id, SavePregnancyCheckupRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        EnsureActive(p);
        var now = clock.GetUtcNow();
        CheckTime(request.At, now);
        var c = new PregnancyCheckup(familyId, id, ParseKind(request.Kind), request.Title, request.At, request.Doctor, request.Place,
            request.RemindMinutes ?? [], userId, now);
        db.PregnancyCheckups.Add(c);
        await ScheduleAsync(c, userId, now, ct);
        await db.SaveChangesAsync(ct);
        return ToDto(c, []);
    }

    public async Task<PregnancyCheckupDto> UpdateAsync(Guid familyId, Guid id, Guid checkupId, SavePregnancyCheckupRequest request, Guid userId,
        CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        EnsureActive(p);
        var c = await FindCheckupAsync(id, checkupId, ct);
        var now = clock.GetUtcNow();
        if (request.At != c.At)
        {
            CheckTime(request.At, now);
        }

        c.Update(ParseKind(request.Kind), request.Title, request.At, request.Doctor, request.Place, request.RemindMinutes ?? []);
        await ScheduleAsync(c, userId, now, ct);
        await db.SaveChangesAsync(ct);
        return await DtoAsync(c, ct);
    }

    /// <summary>The pregnant person or whoever wrote it down.</summary>
    public async Task DeleteAsync(Guid familyId, Guid id, Guid checkupId, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        var c = await FindCheckupAsync(id, checkupId, ct);
        if (p.CarrierUserId != userId && c.CreatedByUserId != userId)
        {
            throw new ForbiddenException("checkup.delete_forbidden", "Only the pregnant person or whoever added it can delete this.");
        }

        await CancelRemindersAsync(c.Id, ct);
        db.PregnancyCheckups.Remove(c);
        await db.SaveChangesAsync(ct);
    }

    /// <summary>"Ben götürürüm": someone who sees everything (not the pregnant person) takes her; she hears it.</summary>
    public async Task<PregnancyCheckupDto> ClaimRideAsync(Guid familyId, Guid id, Guid checkupId, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        EnsureActive(p);
        if (p.CarrierUserId == userId)
        {
            throw new DomainException("checkup.ride_own", "Someone else can take you.");
        }

        var c = await FindCheckupAsync(id, checkupId, ct);
        if (c.DriverUserId is { } other && other != userId)
        {
            throw new DomainException("checkup.ride_taken", "Someone already takes her.");
        }

        if (c.DriverUserId != userId)
        {
            c.SetDriver(userId);
            var tz = await db.FamilyTimeZoneAsync(familyId, ct);
            var when = FamilyTimeZone.ToFamilyTime(c.At, tz).ToString("dd.MM HH:mm");
            var by = await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => u.DisplayName).FirstAsync(ct);
            var carrier = await db.Users.AsNoTracking().Where(u => u.Id == p.CarrierUserId).Select(u => new { u.Id, u.Locale }).FirstAsync(ct);
            await publisher.AddAsync(carrier.Id, familyId, NotificationKind.PregnancyRide,
                Texts.Get(carrier.Locale, "pregnancy.ride.title", ("by", by)),
                Texts.Get(carrier.Locale, "pregnancy.ride.body", ("checkup", c.Title), ("when", when)), null, p.Id,
                $"pregnancy.ride:{c.Id:N}:{userId:N}", ct);
            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }

        return await DtoAsync(c, ct);
    }

    /// <summary>The driver steps back, or the pregnant person clears it.</summary>
    public async Task<PregnancyCheckupDto> ReleaseRideAsync(Guid familyId, Guid id, Guid checkupId, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        var c = await FindCheckupAsync(id, checkupId, ct);
        if (c.DriverUserId is not null && c.DriverUserId != userId && p.CarrierUserId != userId)
        {
            throw new ForbiddenException("checkup.ride_forbidden", "Only the driver or the pregnant person can change this.");
        }

        c.SetDriver(null);
        await db.SaveChangesAsync(ct);
        return await DtoAsync(c, ct);
    }

    public async Task<PregnancyCheckupDto> SetResultAsync(Guid familyId, Guid id, Guid checkupId, string? result, Guid userId, CancellationToken ct)
    {
        await FindFullAsync(familyId, id, userId, ct);
        var c = await FindCheckupAsync(id, checkupId, ct);
        c.SetResult(result);
        await db.SaveChangesAsync(ct);
        return await DtoAsync(c, ct);
    }

    public async Task<PregnancyCheckupDto> AddQuestionAsync(Guid familyId, Guid id, Guid checkupId, string text, Guid userId, CancellationToken ct)
    {
        await FindFullAsync(familyId, id, userId, ct);
        var c = await FindCheckupAsync(id, checkupId, ct);
        if (await db.PregnancyCheckupQuestions.CountAsync(q => q.CheckupId == c.Id, ct) >= PregnancyCheckupQuestion.MaxPerCheckup)
        {
            throw new DomainException("question.limit", "At most 20 questions per check-up.");
        }

        db.PregnancyCheckupQuestions.Add(new PregnancyCheckupQuestion(familyId, c.Id, text, userId, clock.GetUtcNow()));
        await db.SaveChangesAsync(ct);
        return await DtoAsync(c, ct);
    }

    public async Task<PregnancyCheckupDto> UpdateQuestionAsync(Guid familyId, Guid id, Guid checkupId, Guid questionId, bool done, Guid userId,
        CancellationToken ct)
    {
        await FindFullAsync(familyId, id, userId, ct);
        var c = await FindCheckupAsync(id, checkupId, ct);
        var q = await FindQuestionAsync(c.Id, questionId, ct);
        q.SetDone(done);
        await db.SaveChangesAsync(ct);
        return await DtoAsync(c, ct);
    }

    public async Task<PregnancyCheckupDto> DeleteQuestionAsync(Guid familyId, Guid id, Guid checkupId, Guid questionId, Guid userId, CancellationToken ct)
    {
        await FindFullAsync(familyId, id, userId, ct);
        var c = await FindCheckupAsync(id, checkupId, ct);
        db.PregnancyCheckupQuestions.Remove(await FindQuestionAsync(c.Id, questionId, ct));
        await db.SaveChangesAsync(ct);
        return await DtoAsync(c, ct);
    }

    /// <summary>Replaces the check-up's scheduled reminders; only those still ahead are kept.</summary>
    private async Task ScheduleAsync(PregnancyCheckup c, Guid userId, DateTimeOffset now, CancellationToken ct)
    {
        await CancelRemindersAsync(c.Id, ct);
        foreach (var minutes in c.RemindMinutes)
        {
            var fireAt = c.At.AddMinutes(-minutes);
            if (fireAt > now && fireAt < now.AddDays(400))
            {
                db.Reminders.Add(new Reminder(c.FamilyId, userId, ReminderTarget.PregnancyCheckup, c.Id, null, fireAt, now));
            }
        }
    }

    private async Task CancelRemindersAsync(Guid checkupId, CancellationToken ct)
    {
        foreach (var r in await db.Reminders.Where(r => r.Target == ReminderTarget.PregnancyCheckup && r.TargetId == checkupId && r.Status == ReminderStatus.Scheduled)
                     .ToListAsync(ct))
        {
            r.Cancel();
        }
    }

    private static void CheckTime(DateTimeOffset at, DateTimeOffset now)
    {
        if (at < now - MaxPast || at > now + MaxAhead)
        {
            throw new DomainException("checkup.time_invalid", "Check the date.");
        }
    }

    private static void EnsureActive(Pregnancy p)
    {
        if (!p.Active)
        {
            throw new DomainException("pregnancy.closed", "This record is closed.");
        }
    }

    private static PregnancyCheckupKind ParseKind(string kind) =>
        Enum.TryParse<PregnancyCheckupKind>(kind, true, out var k) && Enum.IsDefined(k)
            ? k
            : throw new DomainException("checkup.kind_invalid", "Choose the kind of check-up.");

    private async Task<Pregnancy> FindFullAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await db.Pregnancies.AsNoTracking().FirstOrDefaultAsync(x => x.Id == id && x.FamilyId == familyId, ct);
        return p is not null && p.ViewOf(userId) == PregnancyView.Full ? p : throw new NotFoundException("pregnancy.not_found", "Not found.");
    }

    private async Task<PregnancyCheckup> FindCheckupAsync(Guid pregnancyId, Guid checkupId, CancellationToken ct) =>
        await db.PregnancyCheckups.FirstOrDefaultAsync(c => c.Id == checkupId && c.PregnancyId == pregnancyId, ct)
        ?? throw new NotFoundException("checkup.not_found", "Not found.");

    private async Task<PregnancyCheckupQuestion> FindQuestionAsync(Guid checkupId, Guid questionId, CancellationToken ct) =>
        await db.PregnancyCheckupQuestions.FirstOrDefaultAsync(q => q.Id == questionId && q.CheckupId == checkupId, ct)
        ?? throw new NotFoundException("question.not_found", "Not found.");

    private async Task<PregnancyCheckupDto> DtoAsync(PregnancyCheckup c, CancellationToken ct) =>
        ToDto(c, await db.PregnancyCheckupQuestions.AsNoTracking().Where(q => q.CheckupId == c.Id).OrderBy(q => q.CreatedAt).ToListAsync(ct));

    private static PregnancyCheckupDto ToDto(PregnancyCheckup c, IEnumerable<PregnancyCheckupQuestion> questions) =>
        new(c.Id, c.Kind.ToString(), c.Title, c.At, c.Doctor, c.Place, c.RemindMinutes, c.DriverUserId, c.Result,
            questions.Select(q => new PregnancyCheckupQuestionDto(q.Id, q.Text, q.Done)).ToList(), c.CreatedByUserId);
}

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/pregnancies/{id:guid}/checkups")]
public class PregnancyCheckupsController(PregnancyCheckupService checkups) : ControllerBase
{
    [HttpGet]
    public Task<IReadOnlyList<PregnancyCheckupDto>> List(Guid familyId, Guid id, CancellationToken ct) => checkups.ListAsync(familyId, id, User.UserId(), ct);

    [HttpPost]
    [Idempotent]
    [ProducesResponseType<PregnancyCheckupDto>(201)]
    public async Task<IActionResult> Create(Guid familyId, Guid id, SavePregnancyCheckupRequest request, CancellationToken ct) =>
        StatusCode(201, await checkups.CreateAsync(familyId, id, request, User.UserId(), ct));

    [HttpPut("{checkupId:guid}")]
    public Task<PregnancyCheckupDto> Update(Guid familyId, Guid id, Guid checkupId, SavePregnancyCheckupRequest request, CancellationToken ct) =>
        checkups.UpdateAsync(familyId, id, checkupId, request, User.UserId(), ct);

    [HttpDelete("{checkupId:guid}")]
    public async Task<IActionResult> Delete(Guid familyId, Guid id, Guid checkupId, CancellationToken ct)
    {
        await checkups.DeleteAsync(familyId, id, checkupId, User.UserId(), ct);
        return NoContent();
    }

    [HttpPost("{checkupId:guid}/ride")]
    public Task<PregnancyCheckupDto> ClaimRide(Guid familyId, Guid id, Guid checkupId, CancellationToken ct) =>
        checkups.ClaimRideAsync(familyId, id, checkupId, User.UserId(), ct);

    [HttpDelete("{checkupId:guid}/ride")]
    public Task<PregnancyCheckupDto> ReleaseRide(Guid familyId, Guid id, Guid checkupId, CancellationToken ct) =>
        checkups.ReleaseRideAsync(familyId, id, checkupId, User.UserId(), ct);

    [HttpPut("{checkupId:guid}/result")]
    public Task<PregnancyCheckupDto> Result(Guid familyId, Guid id, Guid checkupId, PregnancyCheckupResultRequest request, CancellationToken ct) =>
        checkups.SetResultAsync(familyId, id, checkupId, request.Result, User.UserId(), ct);

    [HttpPost("{checkupId:guid}/questions")]
    public Task<PregnancyCheckupDto> AddQuestion(Guid familyId, Guid id, Guid checkupId, AddCheckupQuestionRequest request, CancellationToken ct) =>
        checkups.AddQuestionAsync(familyId, id, checkupId, request.Text, User.UserId(), ct);

    [HttpPut("{checkupId:guid}/questions/{questionId:guid}")]
    public Task<PregnancyCheckupDto> UpdateQuestion(Guid familyId, Guid id, Guid checkupId, Guid questionId, UpdateCheckupQuestionRequest request,
        CancellationToken ct) =>
        checkups.UpdateQuestionAsync(familyId, id, checkupId, questionId, request.Done, User.UserId(), ct);

    [HttpDelete("{checkupId:guid}/questions/{questionId:guid}")]
    public Task<PregnancyCheckupDto> DeleteQuestion(Guid familyId, Guid id, Guid checkupId, Guid questionId, CancellationToken ct) =>
        checkups.DeleteQuestionAsync(familyId, id, checkupId, questionId, User.UserId(), ct);
}
