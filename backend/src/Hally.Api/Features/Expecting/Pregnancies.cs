using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Consents;
using Hally.Api.Features.Events;
using Hally.Api.Features.Families;
using Hally.Domain.Common;
using Hally.Domain.Expecting;
using Hally.Domain.Families;
using Hally.Domain.Health;
using Hally.Domain.Planning;
using Hally.Domain.Privacy;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Expecting;

/// <summary>One person's view of the pregnancy-sharing ("Kimler görsün?"): <c>Full</c> or <c>Countdown</c>.</summary>
public record PregnancyViewerDto(Guid UserId, string View);

/// <param name="View"><c>Full</c> (the pregnant person and whom they chose) or <c>Countdown</c>.</param>
/// <param name="DueDate">Full view only.</param>
/// <param name="DueMonth">"2027-04": what a countdown viewer is told instead of the date.</param>
/// <param name="Week">Completed weeks; full view only.</param>
/// <param name="Sharing">Only for the pregnant person.</param>
/// <param name="KeepRecords">Keep the record in the pregnant person's archive (default) or delete it.</param>
public record ClosePregnancyRequest(bool KeepRecords = true);

public record PregnancyDto(
    Guid Id,
    string View,
    bool Mine,
    Guid CarrierUserId,
    string? CarrierName,
    string? Nickname,
    DateOnly? DueDate,
    string DueMonth,
    int DaysLeft,
    int? Week,
    int? DayOfWeek,
    int? Trimester,
    bool ShowToChildren,
    DateTimeOffset? BornAt,
    Guid? BornChildId,
    IReadOnlyList<PregnancyViewerDto>? Sharing,
    DateTimeOffset? ClosedAt = null,
    int BabyCount = 1,
    IReadOnlyList<string?>? Nicknames = null,
    IReadOnlyList<Guid>? BornChildIds = null,
    IReadOnlyList<string?>? ChosenNames = null);

/// <param name="Consent">The pregnant person's explicit consent (KVKK) for keeping this health data; required.</param>
/// <param name="Version">Which version of the consent text was shown.</param>
/// <param name="BabyCount">1, or 2 for twins, 3 for triplets… (up to 6).</param>
/// <param name="Nicknames">One per baby ("Fıstık", "Badem"); null or empty for a baby without one. When given, it wins
/// over <paramref name="Nickname"/>.</param>
public record CreatePregnancyRequest(string? Nickname, DateOnly DueDate, bool Consent, string? Version = null, int BabyCount = 1,
    IReadOnlyList<string?>? Nicknames = null);

/// <param name="BabyCount">Left out: unchanged.</param>
public record UpdatePregnancyRequest(string? Nickname, DateOnly DueDate, int? BabyCount = null, IReadOnlyList<string?>? Nicknames = null);

/// <summary>One baby of twins (or more) in "Bebek doğdu".</summary>
public record BornBabyRequest(string FirstName, decimal? WeightKg = null, decimal? HeightCm = null, string? Color = null);

public record SharePregnancyRequest(IReadOnlyList<PregnancyViewerDto> Viewers, bool ShowToChildren);

/// <param name="KeepRecords">Keep the pregnancy as an archive (true) or delete it now.</param>
/// <param name="HealthConsent">A parent's consent for the baby's health card; needed when a weight or length is given.</param>
/// <param name="Babies">Twins and more: one entry per baby, each becoming its own child profile. When given, it is used
/// instead of <paramref name="FirstName"/>/<paramref name="WeightKg"/>/<paramref name="HeightCm"/>/<paramref name="Color"/>.</param>
public record PregnancyBornRequest(string? FirstName, DateOnly BornOn, decimal? WeightKg = null, decimal? HeightCm = null, bool KeepRecords = true,
    bool HealthConsent = false, string? Color = null, IReadOnlyList<BornBabyRequest>? Babies = null)
{
    public IReadOnlyList<BornBabyRequest> AllBabies => Babies is { Count: > 0 } ? Babies : [new BornBabyRequest(FirstName ?? "", WeightKg, HeightCm, Color)];
}

/// <summary>"Bebek doğdu" answer: the new child profiles (one for a single baby).</summary>
public record PregnancyBornDto(IReadOnlyList<ChildDto> Children);

/// <summary>What a child's phone shows: "Kardeşin geliyor" and the days left (nothing else).</summary>
/// <param name="BabyCount">More than one: "Kardeşlerin geliyor".</param>
public record SiblingCountdownDto(int DaysLeft, int BabyCount = 1);

public class CreatePregnancyRequestValidator : AbstractValidator<CreatePregnancyRequest>
{
    public CreatePregnancyRequestValidator()
    {
        RuleFor(x => x.Nickname).MaximumLength(Pregnancy.MaxNickname);
        RuleFor(x => x.BabyCount).InclusiveBetween(1, Pregnancy.MaxBabies);
    }
}

public class BornBabyRequestValidator : AbstractValidator<BornBabyRequest>
{
    public BornBabyRequestValidator()
    {
        RuleFor(x => x.FirstName).NotEmpty().MaximumLength(40);
        RuleFor(x => x.WeightKg).InclusiveBetween(0.3m, 8m).When(x => x.WeightKg is not null);
        RuleFor(x => x.HeightCm).InclusiveBetween(25m, 70m).When(x => x.HeightCm is not null);
    }
}

public class PregnancyBornRequestValidator : AbstractValidator<PregnancyBornRequest>
{
    public PregnancyBornRequestValidator()
    {
        RuleFor(x => x.FirstName).NotEmpty().MaximumLength(40).When(x => x.Babies is not { Count: > 0 });
        RuleFor(x => x.WeightKg).InclusiveBetween(0.3m, 8m).When(x => x.WeightKg is not null);
        RuleFor(x => x.HeightCm).InclusiveBetween(25m, 70m).When(x => x.HeightCm is not null);
        RuleFor(x => x.Babies!.Count).LessThanOrEqualTo(Pregnancy.MaxBabies).When(x => x.Babies is not null);
        RuleForEach(x => x.Babies).SetValidator(new BornBabyRequestValidator());
    }
}

/// <summary>
/// "Bebek bekliyorum": see <see cref="Pregnancy"/>. A pregnancy is always the caller's own (only a parent of the family
/// can add one, for themselves). Everyone else sees only what the pregnant person shared with them; a pregnancy that is
/// not shared with someone does not exist for them (404, never 403, so its existence is not leaked). For the same
/// reason nothing about it goes to the family's audit log (which other parents can export); the consent log, which
/// only the pregnant person exports, records it.
/// </summary>
public class PregnancyService(HallyDbContext db, TimeProvider clock)
{
    /// <summary>One active pregnancy per person.</summary>
    public async Task<IReadOnlyList<PregnancyDto>> ListAsync(Guid familyId, Guid userId, bool archived, CancellationToken ct)
    {
        var all = await db.Pregnancies.AsNoTracking().Where(p => p.FamilyId == familyId && (archived || (p.BornAt == null && p.ClosedAt == null)))
            .OrderBy(p => p.DueDate).ToListAsync(ct);
        var visible = all.Where(p => p.ViewOf(userId) is not null).ToList();
        return await ToDtosAsync(familyId, visible, userId, ct);
    }

    public async Task<PregnancyDto> GetAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await FindVisibleAsync(familyId, id, userId, ct);
        return (await ToDtosAsync(familyId, [p], userId, ct))[0];
    }

    public async Task<PregnancyDto> CreateAsync(Guid familyId, CreatePregnancyRequest request, Guid userId, CancellationToken ct)
    {
        if (!request.Consent)
        {
            throw new DomainException("pregnancy.consent_required", "Give your consent to keep this health data.");
        }

        if (await db.Pregnancies.AnyAsync(p => p.FamilyId == familyId && p.CarrierUserId == userId && p.BornAt == null && p.ClosedAt == null, ct))
        {
            throw new DomainException("pregnancy.exists", "You already have a pregnancy in Hally.");
        }

        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, await db.FamilyTimeZoneAsync(familyId, ct));
        var pregnancy = new Pregnancy(familyId, userId, request.Nickname, request.DueDate, today, now, request.BabyCount, request.Nicknames);
        db.Pregnancies.Add(pregnancy);
        db.ConsentRecords.Add(new ConsentRecord(ConsentKind.Pregnancy, ConsentAction.Given, userId, familyId, null, "self",
            request.Version ?? ConsentTexts.Current, now));
        await db.SaveChangesAsync(ct);
        return (await ToDtosAsync(familyId, [pregnancy], userId, ct))[0];
    }

    public async Task<PregnancyDto> UpdateAsync(Guid familyId, Guid id, UpdatePregnancyRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindOwnAsync(familyId, id, userId, ct);
        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), await db.FamilyTimeZoneAsync(familyId, ct));
        p.Update(request.Nickname, request.DueDate, today, request.BabyCount, request.Nicknames);
        await db.SaveChangesAsync(ct);
        return (await ToDtosAsync(familyId, [p], userId, ct))[0];
    }

    /// <summary>"Kimler görsün?". Each viewer must be another adult member of the family (parent, caregiver or
    /// "Aile üyesi"); a caregiver can only get the countdown.</summary>
    public async Task<PregnancyDto> ShareAsync(Guid familyId, Guid id, SharePregnancyRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindOwnAsync(familyId, id, userId, ct);
        var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).ToDictionaryAsync(m => m.UserId, ct);
        var full = new List<Guid>();
        var countdown = new List<Guid>();
        foreach (var v in request.Viewers)
        {
            if (v.UserId == userId)
            {
                continue;
            }

            if (!members.TryGetValue(v.UserId, out var member))
            {
                throw new DomainException("pregnancy.viewer_not_member", "Only people in your family can see this.");
            }

            if (!Enum.TryParse<PregnancyView>(v.View, true, out var view))
            {
                throw new DomainException("pregnancy.view_invalid", "Choose what they see.");
            }

            if (view == PregnancyView.Full && !member.IsParent)
            {
                throw new DomainException("pregnancy.full_parents_only", "Only a parent can see everything; others can see the countdown.");
            }

            (view == PregnancyView.Full ? full : countdown).Add(v.UserId);
        }

        p.Share(full, countdown, request.ShowToChildren);
        await db.SaveChangesAsync(ct);
        return (await ToDtosAsync(familyId, [p], userId, ct))[0];
    }

    /// <summary>"Bebek doğdu": the baby becomes a child profile (twins: one profile each). The pregnant person or a
    /// parent who sees everything can do it (often the partner, from the hospital corridor).</summary>
    public async Task<PregnancyBornDto> BornAsync(Guid familyId, Guid id, PregnancyBornRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindVisibleAsync(familyId, id, userId, ct, tracked: true);
        if (p.ViewOf(userId) != PregnancyView.Full)
        {
            throw new NotFoundException("pregnancy.not_found", "Not found.");
        }

        if (!p.Active)
        {
            throw new DomainException("pregnancy.already_born", "This baby was already added.");
        }

        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, await db.FamilyTimeZoneAsync(familyId, ct));
        if (request.BornOn > today || request.BornOn < today.AddDays(-60))
        {
            throw new DomainException("pregnancy.born_on_invalid", "Check the birth date.");
        }

        var babies = request.AllBabies;
        if (babies.Count > p.BabyCount)
        {
            throw new DomainException("pregnancy.baby_count_invalid", "Choose how many babies.");
        }

        if (babies.Any(b => b.WeightKg is not null || b.HeightCm is not null) && !request.HealthConsent)
        {
            throw new DomainException("health.consent_required", "Give your consent to keep the baby's health card.");
        }

        var family = await db.Families.Include(f => f.Children).FirstAsync(f => f.Id == familyId, ct);
        var children = new List<Child>();
        foreach (var baby in babies)
        {
            var child = family.AddChild(baby.FirstName, request.BornOn.Year, baby.Color);
            child.SetBornOn(request.BornOn);
            children.Add(child);
            if (request.HealthConsent)
            {
                child.GiveHealthConsent(HealthConsentMode.Parent, userId, now);
                db.ConsentRecords.Add(new ConsentRecord(ConsentKind.Health, ConsentAction.Given, userId, familyId, child.Id, "parent",
                    ConsentTexts.Current, now));
            }

            if (baby.WeightKg is not null || baby.HeightCm is not null)
            {
                db.GrowthMeasurements.Add(new GrowthMeasurement(familyId, child.Id, request.BornOn, baby.HeightCm, baby.WeightKg, null, userId, today, now));
            }
        }

        if (request.KeepRecords)
        {
            p.Born(children.Select(c => c.Id).ToList(), now);
        }
        else
        {
            db.Pregnancies.Remove(p);
            db.ConsentRecords.Add(new ConsentRecord(ConsentKind.Pregnancy, ConsentAction.Withdrawn, userId, familyId, null, null, ConsentTexts.Current, now));
        }
        await db.SaveChangesAsync(ct);
        return new PregnancyBornDto(children.Select(ChildDto.From).ToList());
    }

    /// <summary>"Hamilelik kaydını kapat" (not a birth): with <paramref name="keepRecords"/> the record stays in the pregnant
    /// person's archive and no one else sees it; otherwise it is deleted. Nothing is sent to anyone.</summary>
    public async Task CloseAsync(Guid familyId, Guid id, bool keepRecords, Guid userId, CancellationToken ct)
    {
        if (!keepRecords)
        {
            await DeleteAsync(familyId, id, userId, ct);
            return;
        }

        var p = await FindOwnAsync(familyId, id, userId, ct);
        p.Close(clock.GetUtcNow());
        await db.SaveChangesAsync(ct);
    }

    /// <summary>Deletes the pregnancy and everything kept with it; only the pregnant person can.</summary>
    public async Task DeleteAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await FindOwnAsync(familyId, id, userId, ct);
        var now = clock.GetUtcNow();
        db.Pregnancies.Remove(p);
        db.ConsentRecords.Add(new ConsentRecord(ConsentKind.Pregnancy, ConsentAction.Withdrawn, userId, familyId, null, null, ConsentTexts.Current, now));
        await db.SaveChangesAsync(ct);
    }

    /// <summary>A child's phone: the soonest shared pregnancy, as days left only.</summary>
    public async Task<SiblingCountdownDto?> ForChildAsync(Guid familyId, string timeZoneId, CancellationToken ct)
    {
        var p = await db.Pregnancies.AsNoTracking().Where(x => x.FamilyId == familyId && x.BornAt == null && x.ClosedAt == null && x.ShowToChildren)
            .OrderBy(x => x.DueDate).FirstOrDefaultAsync(ct);
        return p is null ? null : new SiblingCountdownDto(Math.Max(0, p.DaysLeft(FamilyTimeZone.LocalDate(clock.GetUtcNow(), timeZoneId))), p.BabyCount);
    }

    /// <summary>Someone leaves the family: their own pregnancies go (with everything kept for them), and they no longer
    /// see anyone else's.</summary>
    public static async Task OnLeaveAsync(HallyDbContext db, Guid familyId, Guid userId, CancellationToken ct)
    {
        await db.Pregnancies.Where(p => p.FamilyId == familyId && p.CarrierUserId == userId).ExecuteDeleteAsync(ct);
        foreach (var p in await db.Pregnancies.Where(p => p.FamilyId == familyId && (p.FullViewers.Contains(userId) || p.CountdownViewers.Contains(userId)))
                     .ToListAsync(ct))
        {
            p.Forget(userId);
        }

        await PregnancyNameService.ForgetAsync(db, familyId, userId, ct);
    }

    private async Task<Pregnancy> FindVisibleAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct, bool tracked = false)
    {
        var query = tracked ? db.Pregnancies : db.Pregnancies.AsNoTracking();
        var p = await query.FirstOrDefaultAsync(x => x.Id == id && x.FamilyId == familyId, ct);
        return p is not null && p.ViewOf(userId) is not null ? p : throw new NotFoundException("pregnancy.not_found", "Not found.");
    }

    private async Task<Pregnancy> FindOwnAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await db.Pregnancies.FirstOrDefaultAsync(x => x.Id == id && x.FamilyId == familyId, ct);
        if (p is null || p.ViewOf(userId) is null)
        {
            throw new NotFoundException("pregnancy.not_found", "Not found.");
        }

        return p.CarrierUserId == userId ? p : throw new ForbiddenException("pregnancy.carrier_only", "Only the pregnant person can change this.");
    }

    private async Task<List<PregnancyDto>> ToDtosAsync(Guid familyId, List<Pregnancy> list, Guid userId, CancellationToken ct)
    {
        if (list.Count == 0)
        {
            return [];
        }

        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), await db.FamilyTimeZoneAsync(familyId, ct));
        var carriers = list.Select(p => p.CarrierUserId).Distinct().ToList();
        var names = await db.Users.AsNoTracking().Where(u => carriers.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        return list.Select(p =>
        {
            var full = p.ViewOf(userId) == PregnancyView.Full;
            var mine = p.CarrierUserId == userId;
            var days = p.DaysPregnant(today);
            return new PregnancyDto(p.Id, full ? "Full" : "Countdown", mine, p.CarrierUserId, names.GetValueOrDefault(p.CarrierUserId), p.Nickname,
                full ? p.DueDate : null, $"{p.DueDate:yyyy-MM}", p.DaysLeft(today),
                full ? p.Week(today) : null, full ? Math.Max(0, days) % 7 : null, full ? p.Trimester(today) : null,
                p.ShowToChildren, p.BornAt, p.BornChildId,
                mine
                    ? p.FullViewers.Select(v => new PregnancyViewerDto(v, "Full")).Concat(p.CountdownViewers.Select(v => new PregnancyViewerDto(v, "Countdown"))).ToList()
                    : null, p.ClosedAt, p.BabyCount,
                Enumerable.Range(0, p.BabyCount).Select(p.NicknameOf).ToList(), full ? p.BornChildIds : null,
                // "İsim bulalım": a decided name can be a surprise, so only those who choose names see it.
                full ? Enumerable.Range(0, p.BabyCount).Select(p.ChosenNameOf).ToList() : null);
        }).ToList();
    }
}

/// <summary>"Bebek bekliyorum". Adding one is for a parent, for themselves; caregivers and "Aile üyesi" read the
/// countdown when it was shared with them.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/pregnancies")]
public class PregnanciesController(PregnancyService pregnancies) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet]
    public Task<IReadOnlyList<PregnancyDto>> List(Guid familyId, [FromQuery] bool archived, CancellationToken ct) =>
        pregnancies.ListAsync(familyId, User.UserId(), archived, ct);

    [CaregiverAllowed]
    [HttpGet("{id:guid}")]
    public Task<PregnancyDto> Get(Guid familyId, Guid id, CancellationToken ct) => pregnancies.GetAsync(familyId, id, User.UserId(), ct);

    [HttpPost]
    [Idempotent]
    [ProducesResponseType<PregnancyDto>(201)]
    public async Task<IActionResult> Create(Guid familyId, CreatePregnancyRequest request, CancellationToken ct) =>
        StatusCode(201, await pregnancies.CreateAsync(familyId, request, User.UserId(), ct));

    [HttpPut("{id:guid}")]
    public Task<PregnancyDto> Update(Guid familyId, Guid id, UpdatePregnancyRequest request, CancellationToken ct) =>
        pregnancies.UpdateAsync(familyId, id, request, User.UserId(), ct);

    [HttpPut("{id:guid}/sharing")]
    public Task<PregnancyDto> Share(Guid familyId, Guid id, SharePregnancyRequest request, CancellationToken ct) =>
        pregnancies.ShareAsync(familyId, id, request, User.UserId(), ct);

    [HttpPost("{id:guid}/born")]
    [Idempotent]
    [ProducesResponseType<ChildDto>(201)]
    [ProducesResponseType<PregnancyBornDto>(201)]
    public async Task<IActionResult> Born(Guid familyId, Guid id, PregnancyBornRequest request, CancellationToken ct)
    {
        var born = await pregnancies.BornAsync(familyId, id, request, User.UserId(), ct);

        // A request with "babies" (twins and more) gets every child; the single-baby form keeps its old answer.
        return StatusCode(201, request.Babies is { Count: > 0 } ? born : born.Children[0]);
    }

    [HttpPost("{id:guid}/close")]
    public async Task<IActionResult> Close(Guid familyId, Guid id, ClosePregnancyRequest request, CancellationToken ct)
    {
        await pregnancies.CloseAsync(familyId, id, request.KeepRecords, User.UserId(), ct);
        return NoContent();
    }

    [HttpDelete("{id:guid}")]
    public async Task<IActionResult> Delete(Guid familyId, Guid id, CancellationToken ct)
    {
        await pregnancies.DeleteAsync(familyId, id, User.UserId(), ct);
        return NoContent();
    }
}
