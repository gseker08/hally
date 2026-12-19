using FluentValidation;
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

/// <param name="ClaimedBy">First name of whoever said "Ben alırım".</param>
public record PregnancyHelpDto(Guid Id, string Text, DateOnly? Day, Guid? ClaimedByUserId, string? ClaimedBy, bool Done, Guid CreatedByUserId);

public record SavePregnancyHelpRequest(string Text, DateOnly? Day = null);

public record PregnancyHelpDoneRequest(bool Done);

/// <param name="Feeling"><c>Fine</c>, <c>Tired</c> or <c>NeedSupport</c>; null when not answered today.</param>
/// <param name="Recent">The last two weeks, newest first, for her own look back.</param>
public record PregnancyFeelingDto(string? Feeling, bool Told, IReadOnlyList<PregnancyFeelingDayDto> Recent);

public record PregnancyFeelingDayDto(DateOnly Day, string Feeling);

public record PregnancyFeelingRequest(string Feeling, bool Tell = false);

public class SavePregnancyHelpRequestValidator : AbstractValidator<SavePregnancyHelpRequest>
{
    public SavePregnancyHelpRequestValidator() => RuleFor(x => x.Text).NotEmpty().MaximumLength(PregnancyHelp.MaxText);
}

public class PregnancyFeelingRequestValidator : AbstractValidator<PregnancyFeelingRequest>
{
    public PregnancyFeelingRequestValidator() => RuleFor(x => x.Feeling).Must(f => Enum.TryParse<PregnancyFeelingKind>(f, true, out _));
}

/// <summary>
/// "Yardım listesi" and "Nasılsın?". The help list is for everyone who sees the pregnancy, the countdown included:
/// those who see everything add things, anyone says "Ben alırım". "Nasılsın?" is the pregnant person's alone; with
/// "Destek lazım" she may let those who see everything know, with no detail. Everyone else gets 404.
/// </summary>
public class PregnancyHelpService(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock)
{
    private const int RecentDays = 14;

    /// <summary>Done things drop off the list a week after they were done.</summary>
    private static readonly TimeSpan KeepDone = TimeSpan.FromDays(7);

    public async Task<IReadOnlyList<PregnancyHelpDto>> ListAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await FindAsync(familyId, id, userId, ct);
        var since = clock.GetUtcNow() - KeepDone;
        var items = await db.PregnancyHelps.AsNoTracking().Where(h => h.PregnancyId == p.Id && (!h.Done || h.DoneAt > since)).ToListAsync(ct);
        return await DtosAsync(p, items, ct);
    }

    public async Task<PregnancyHelpDto> AddAsync(Guid familyId, Guid id, SavePregnancyHelpRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        if (await db.PregnancyHelps.CountAsync(h => h.PregnancyId == id && !h.Done, ct) >= PregnancyHelp.MaxOpen)
        {
            throw new DomainException("help.too_many", $"At most {PregnancyHelp.MaxOpen} open things.");
        }

        var help = new PregnancyHelp(familyId, id, request.Text, request.Day, userId, clock.GetUtcNow());
        db.PregnancyHelps.Add(help);
        var by = await NameAsync(userId, ct) ?? "";
        var viewers = Viewers(p).Where(v => v != userId).ToList();
        viewers = await db.FamilyMembers.AsNoTracking().WithAccess(clock.GetUtcNow()).Where(m => m.FamilyId == familyId && viewers.Contains(m.UserId))
            .Select(m => m.UserId).ToListAsync(ct);
        foreach (var to in viewers)
        {
            var locale = await db.Users.AsNoTracking().Where(u => u.Id == to).Select(u => u.Locale).FirstAsync(ct);
            await publisher.AddAsync(to, familyId, NotificationKind.PregnancyHelp, Texts.Get(locale, "pregnancy.help.added.title", ("by", by)), Line(help),
                null, p.Id, $"pregnancy.help:{help.Id:N}:{to:N}", ct);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return (await DtosAsync(p, [help], ct))[0];
    }

    public async Task<PregnancyHelpDto> UpdateAsync(Guid familyId, Guid id, Guid helpId, SavePregnancyHelpRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        var help = await FindHelpAsync(id, helpId, ct);
        help.Update(request.Text, request.Day);
        await db.SaveChangesAsync(ct);
        return (await DtosAsync(p, [help], ct))[0];
    }

    public async Task DeleteAsync(Guid familyId, Guid id, Guid helpId, Guid userId, CancellationToken ct)
    {
        await FindFullAsync(familyId, id, userId, ct);
        db.PregnancyHelps.Remove(await FindHelpAsync(id, helpId, ct));
        await db.SaveChangesAsync(ct);
    }

    /// <summary>"Ben alırım" (or step back). The pregnant person hears who took it.</summary>
    public async Task<PregnancyHelpDto> ClaimAsync(Guid familyId, Guid id, Guid helpId, bool take, Guid userId, CancellationToken ct)
    {
        var p = await FindAsync(familyId, id, userId, ct);
        EnsureOpen(p);
        var help = await FindHelpAsync(id, helpId, ct);
        if (take)
        {
            if (help.ClaimedByUserId is { } other && other != userId && p.ViewOf(other) is not null)
            {
                throw new DomainException("help.taken", "Someone already takes this.");
            }

            if (help.ClaimedByUserId != userId)
            {
                help.Claim(userId);
                if (p.CarrierUserId != userId)
                {
                    var locale = await db.Users.AsNoTracking().Where(u => u.Id == p.CarrierUserId).Select(u => u.Locale).FirstAsync(ct);
                    await publisher.AddAsync(p.CarrierUserId, familyId, NotificationKind.PregnancyHelpTaken,
                        Texts.Get(locale, "pregnancy.help.taken.title", ("by", await NameAsync(userId, ct) ?? "")), Line(help), null, p.Id,
                        $"pregnancy.help.taken:{help.Id:N}:{userId:N}", ct);
                }
            }
        }
        else if (help.ClaimedByUserId is { } holder)
        {
            if (holder != userId && p.ViewOf(userId) != PregnancyView.Full)
            {
                throw new NotFoundException("help.not_found", "Not found.");
            }

            help.Claim(null);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return (await DtosAsync(p, [help], ct))[0];
    }

    /// <summary>Done: by whoever took it or by those who see everything.</summary>
    public async Task<PregnancyHelpDto> DoneAsync(Guid familyId, Guid id, Guid helpId, bool done, Guid userId, CancellationToken ct)
    {
        var p = await FindAsync(familyId, id, userId, ct);
        EnsureOpen(p);
        var help = await FindHelpAsync(id, helpId, ct);
        if (p.ViewOf(userId) != PregnancyView.Full && help.ClaimedByUserId != userId)
        {
            throw new DomainException("help.take_first", "Say \"Ben alırım\" first.");
        }

        help.Finish(done, clock.GetUtcNow());
        await db.SaveChangesAsync(ct);
        return (await DtosAsync(p, [help], ct))[0];
    }

    public async Task<PregnancyFeelingDto> FeelingAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await FindOwnAsync(familyId, id, userId, ct);
        return await FeelingDtoAsync(p, ct);
    }

    /// <summary>"Nasılsın?": one answer a day; "Destek lazım" with <paramref name="request"/>.Tell lets her partner know once a day.</summary>
    public async Task<PregnancyFeelingDto> AnswerAsync(Guid familyId, Guid id, PregnancyFeelingRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindOwnAsync(familyId, id, userId, ct);
        EnsureOpen(p);
        var feeling = Enum.Parse<PregnancyFeelingKind>(request.Feeling, true);
        var today = await TodayAsync(familyId, ct);
        var row = await db.PregnancyFeelings.FirstOrDefaultAsync(f => f.PregnancyId == id && f.Day == today, ct);
        if (row is null)
        {
            row = new PregnancyFeeling(familyId, id, today, clock.GetUtcNow());
            db.PregnancyFeelings.Add(row);
        }

        row.Answer(feeling, request.Tell);
        if (row.Told)
        {
            var name = (await NameAsync(userId, ct)) ?? "";
            foreach (var to in p.FullViewers)
            {
                var locale = await db.Users.AsNoTracking().Where(u => u.Id == to).Select(u => u.Locale).FirstOrDefaultAsync(ct);
                await publisher.AddAsync(to, familyId, NotificationKind.PregnancySupport, Texts.Get(locale, "pregnancy.support.title", ("name", name)),
                    Texts.Get(locale, "pregnancy.support.body"), null, p.Id, $"pregnancy.support:{p.Id:N}:{today:yyyyMMdd}:{to:N}", ct);
            }
        }

        await db.SaveChangesAsync(ct);
        if (row.Told)
        {
            await publisher.FlushPushAsync(ct);
        }

        return await FeelingDtoAsync(p, ct);
    }

    private async Task<PregnancyFeelingDto> FeelingDtoAsync(Pregnancy p, CancellationToken ct)
    {
        var today = await TodayAsync(p.FamilyId, ct);
        var from = today.AddDays(-RecentDays);
        var rows = await db.PregnancyFeelings.AsNoTracking().Where(f => f.PregnancyId == p.Id && f.Day > from).OrderByDescending(f => f.Day).ToListAsync(ct);
        var now = rows.FirstOrDefault(r => r.Day == today);
        return new PregnancyFeelingDto(now?.Feeling.ToString(), now?.Told ?? false, rows.Select(r => new PregnancyFeelingDayDto(r.Day, r.Feeling.ToString())).ToList());
    }

    private async Task<DateOnly> TodayAsync(Guid familyId, CancellationToken ct) =>
        FamilyTimeZone.LocalDate(clock.GetUtcNow(), await db.FamilyTimeZoneAsync(familyId, ct));

    private static string Line(PregnancyHelp h) => h.Day is { } d ? $"{h.Text} · {d:dd.MM}" : h.Text;

    private static IEnumerable<Guid> Viewers(Pregnancy p) => new[] { p.CarrierUserId }.Concat(p.FullViewers).Concat(p.CountdownViewers).Distinct();

    private async Task<string?> NameAsync(Guid userId, CancellationToken ct) =>
        await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => u.DisplayName).FirstOrDefaultAsync(ct);

    private async Task<List<PregnancyHelpDto>> DtosAsync(Pregnancy p, IReadOnlyList<PregnancyHelp> items, CancellationToken ct)
    {
        // Whoever no longer sees the pregnancy holds nothing on it.
        var ids = items.Where(h => h.ClaimedByUserId != null).Select(h => h.ClaimedByUserId!.Value).Distinct().ToList();
        var names = await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        return items
            .OrderBy(h => h.Done).ThenBy(h => h.Day ?? DateOnly.MaxValue).ThenBy(h => h.CreatedAt)
            .Select(h =>
            {
                var holder = h.ClaimedByUserId is { } c && p.ViewOf(c) is not null ? c : (Guid?)null;
                return new PregnancyHelpDto(h.Id, h.Text, h.Day, holder, holder is { } x ? names.GetValueOrDefault(x) : null, h.Done, h.CreatedByUserId);
            }).ToList();
    }

    private static void EnsureOpen(Pregnancy p)
    {
        // The list carries on after the birth; an archived (closed) pregnancy is read-only.
        if (p.ClosedAt is not null)
        {
            throw new DomainException("pregnancy.closed", "This pregnancy is archived.");
        }
    }

    private async Task<Pregnancy> FindAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await db.Pregnancies.AsNoTracking().FirstOrDefaultAsync(x => x.Id == id && x.FamilyId == familyId, ct);
        return p?.ViewOf(userId) is not null ? p : throw new NotFoundException("pregnancy.not_found", "Not found.");
    }

    private async Task<Pregnancy> FindFullAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await FindAsync(familyId, id, userId, ct);
        if (p.ViewOf(userId) != PregnancyView.Full)
        {
            throw new NotFoundException("pregnancy.not_found", "Not found.");
        }

        EnsureOpen(p);
        return p;
    }

    /// <summary>Only the pregnant person herself.</summary>
    private async Task<Pregnancy> FindOwnAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await db.Pregnancies.AsNoTracking().FirstOrDefaultAsync(x => x.Id == id && x.FamilyId == familyId, ct);
        return p is not null && p.CarrierUserId == userId ? p : throw new NotFoundException("pregnancy.not_found", "Not found.");
    }

    private async Task<PregnancyHelp> FindHelpAsync(Guid pregnancyId, Guid helpId, CancellationToken ct) =>
        await db.PregnancyHelps.FirstOrDefaultAsync(h => h.Id == helpId && h.PregnancyId == pregnancyId, ct)
        ?? throw new NotFoundException("help.not_found", "Not found.");
}

/// <summary>Everyone who sees the pregnancy (caregivers with the countdown included) reads the help list.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/pregnancies/{id:guid}")]
public class PregnancyHelpController(PregnancyHelpService help) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet("help")]
    public Task<IReadOnlyList<PregnancyHelpDto>> List(Guid familyId, Guid id, CancellationToken ct) => help.ListAsync(familyId, id, User.UserId(), ct);

    [HttpPost("help")]
    [Idempotent]
    [ProducesResponseType<PregnancyHelpDto>(201)]
    public async Task<IActionResult> Add(Guid familyId, Guid id, SavePregnancyHelpRequest request, CancellationToken ct) =>
        StatusCode(201, await help.AddAsync(familyId, id, request, User.UserId(), ct));

    [HttpPut("help/{helpId:guid}")]
    public Task<PregnancyHelpDto> Update(Guid familyId, Guid id, Guid helpId, SavePregnancyHelpRequest request, CancellationToken ct) =>
        help.UpdateAsync(familyId, id, helpId, request, User.UserId(), ct);

    [HttpDelete("help/{helpId:guid}")]
    public async Task<IActionResult> Delete(Guid familyId, Guid id, Guid helpId, CancellationToken ct)
    {
        await help.DeleteAsync(familyId, id, helpId, User.UserId(), ct);
        return NoContent();
    }

    [CaregiverAllowed]
    [HttpPost("help/{helpId:guid}/claim")]
    public Task<PregnancyHelpDto> Claim(Guid familyId, Guid id, Guid helpId, CancellationToken ct) =>
        help.ClaimAsync(familyId, id, helpId, true, User.UserId(), ct);

    [CaregiverAllowed]
    [HttpDelete("help/{helpId:guid}/claim")]
    public Task<PregnancyHelpDto> Release(Guid familyId, Guid id, Guid helpId, CancellationToken ct) =>
        help.ClaimAsync(familyId, id, helpId, false, User.UserId(), ct);

    [CaregiverAllowed]
    [HttpPut("help/{helpId:guid}/done")]
    public Task<PregnancyHelpDto> Done(Guid familyId, Guid id, Guid helpId, PregnancyHelpDoneRequest request, CancellationToken ct) =>
        help.DoneAsync(familyId, id, helpId, request.Done, User.UserId(), ct);

    [HttpGet("feeling")]
    public Task<PregnancyFeelingDto> Feeling(Guid familyId, Guid id, CancellationToken ct) => help.FeelingAsync(familyId, id, User.UserId(), ct);

    [HttpPut("feeling")]
    public Task<PregnancyFeelingDto> Answer(Guid familyId, Guid id, PregnancyFeelingRequest request, CancellationToken ct) =>
        help.AnswerAsync(familyId, id, request, User.UserId(), ct);
}
