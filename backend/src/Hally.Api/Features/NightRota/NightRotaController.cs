using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Events;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Feeding;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.NightRota;

public record NightPersonDto(Guid UserId, string Name);

/// <param name="Swapped">Handed over with "Değiş" (not the plan's person).</param>
public record NightDto(DateOnly Night, Guid? UserId, string? Name, bool Swapped);

public record NightWakesDto(Guid UserId, string Name, int Count);

/// <param name="Tonight">The night going on now (until noon, last night).</param>
/// <param name="Nights">Tonight and the six after it. For a caregiver only their own nights.</param>
/// <param name="ByDay">"Gün gün": Monday first; null for a night with nobody.</param>
/// <param name="Wakes">Feeds and diaper changes between 22:00 and 06:00 in the last seven days, per person (parents only).</param>
/// <param name="People">Who can be in the rota (parents only).</param>
public record NightRotaDto(string Mode, IReadOnlyList<Guid> Order, DateOnly StartsOn, IReadOnlyList<Guid?> ByDay, string RemindAt, NightDto Tonight,
    IReadOnlyList<NightDto> Nights, IReadOnlyList<NightWakesDto> Wakes, IReadOnlyList<NightPersonDto> People, bool CanEdit);

/// <param name="StartsOn">"Dönüşümlü": the night the first person has; defaults to tonight.</param>
public record SaveNightRotaRequest(NightRotaMode Mode, List<Guid>? Order = null, DateOnly? StartsOn = null, List<Guid?>? ByDay = null, TimeOnly? RemindAt = null);

public record NightSwapRequest(DateOnly Night, Guid UserId);

public class SaveNightRotaRequestValidator : AbstractValidator<SaveNightRotaRequest>
{
    public SaveNightRotaRequestValidator()
    {
        RuleFor(x => x.Mode).IsInEnum();
        RuleFor(x => x.Order).Must(o => o is null || o.Count <= Hally.Domain.Feeding.NightRota.MaxPeople);
        RuleFor(x => x.ByDay).Must(d => d is null || d.Count == 7);
    }
}

/// <summary>
/// "Gece sırası": who gets up for the baby tonight. Parents set the rota; anyone on it can hand a night over ("Değiş").
/// A caregiver or family member in the rota sees only their own nights. Night wakes are counted from the feeds and
/// diaper changes that were logged at night, so the load is visible without extra taps.
/// </summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/night-rota")]
public class NightRotaController(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet]
    public async Task<NightRotaDto> Get(Guid familyId, CancellationToken ct) => await DtoAsync(familyId, ct);

    [HttpPut]
    public async Task<NightRotaDto> Save(Guid familyId, SaveNightRotaRequest request, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var members = await MemberIdsAsync(familyId, ct);
        var ids = (request.Order ?? []).Concat((request.ByDay ?? []).OfType<Guid>()).ToList();
        if (ids.Any(id => !members.Contains(id)))
        {
            throw new DomainException("night.person_invalid", "Pick people from the family.");
        }

        var rota = await db.NightRotas.FirstOrDefaultAsync(r => r.FamilyId == familyId, ct);
        if (rota is null)
        {
            rota = new Hally.Domain.Feeding.NightRota(familyId, now);
            db.NightRotas.Add(rota);
        }

        var tonight = Hally.Domain.Feeding.NightRota.NightOf(await LocalNowAsync(familyId, ct));
        rota.Set(request.Mode, request.Order ?? [], request.StartsOn ?? tonight, request.ByDay ?? [], request.RemindAt ?? new TimeOnly(22, 0), now);
        await db.SaveChangesAsync(ct);
        return await DtoAsync(familyId, ct);
    }

    /// <summary>"Değiş": hands a night to someone else. Parents, or whoever has that night.</summary>
    [CaregiverAllowed]
    [HttpPost("swaps")]
    public async Task<NightRotaDto> Swap(Guid familyId, NightSwapRequest request, CancellationToken ct)
    {
        var me = User.UserId();
        var now = clock.GetUtcNow();
        var rota = await db.NightRotas.AsNoTracking().FirstOrDefaultAsync(r => r.FamilyId == familyId && r.Mode != NightRotaMode.Off, ct)
                   ?? throw new NotFoundException("night.not_found", "There is no night rota.");
        var tonight = Hally.Domain.Feeding.NightRota.NightOf(await LocalNowAsync(familyId, ct));
        if (request.Night < tonight || request.Night > tonight.AddDays(13))
        {
            throw new DomainException("night.date_invalid", "Pick a night in the next two weeks.");
        }

        var swap = await db.NightRotaSwaps.FirstOrDefaultAsync(s => s.FamilyId == familyId && s.Night == request.Night, ct);
        var current = swap?.UserId ?? rota.On(request.Night);
        if (!HttpContext.IsParent() && current != me)
        {
            throw new ForbiddenException("night.not_yours", "Only the person on that night or a parent can hand it over.");
        }

        if (!(await MemberIdsAsync(familyId, ct)).Contains(request.UserId))
        {
            throw new DomainException("night.person_invalid", "Pick people from the family.");
        }

        if (request.UserId == current)
        {
            return await DtoAsync(familyId, ct);
        }

        if (swap is null)
        {
            db.NightRotaSwaps.Add(new NightRotaSwap(familyId, request.Night, request.UserId, me, now));
        }
        else
        {
            swap.Hand(request.UserId, me);
        }

        if (request.UserId != me)
        {
            var users = await db.Users.AsNoTracking().Where(u => u.Id == me || u.Id == request.UserId).ToDictionaryAsync(u => u.Id, ct);
            var to = users[request.UserId];
            var day = request.Night == tonight ? Texts.Get(to.Locale, "night.tonight") : request.Night.ToDateTime(TimeOnly.MinValue)
                .ToString("d MMMM dddd", System.Globalization.CultureInfo.GetCultureInfo(to.Locale));
            await publisher.AddAsync(request.UserId, familyId, NotificationKind.NightSwap,
                Texts.Get(to.Locale, "night.swap.title", ("name", users[me].DisplayName.Split(' ')[0]), ("night", day)),
                Texts.Get(to.Locale, "night.swap.body"), null, null, $"night:swap:{familyId:N}:{request.Night:yyyyMMdd}:{request.UserId:N}", ct);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return await DtoAsync(familyId, ct);
    }

    private async Task<HashSet<Guid>> MemberIdsAsync(Guid familyId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).ToListAsync(ct);
        return members.Where(m => m.HasAccess(now)).Select(m => m.UserId).ToHashSet();
    }

    private async Task<DateTime> LocalNowAsync(Guid familyId, CancellationToken ct) =>
        FamilyTimeZone.ToFamilyTime(clock.GetUtcNow(), await db.FamilyTimeZoneAsync(familyId, ct)).DateTime;

    private async Task<NightRotaDto> DtoAsync(Guid familyId, CancellationToken ct)
    {
        var me = User.UserId();
        var parent = HttpContext.IsParent();
        var tz = await db.FamilyTimeZoneAsync(familyId, ct);
        var now = clock.GetUtcNow();
        var tonight = Hally.Domain.Feeding.NightRota.NightOf(FamilyTimeZone.ToFamilyTime(now, tz).DateTime);
        var rota = await db.NightRotas.AsNoTracking().FirstOrDefaultAsync(r => r.FamilyId == familyId, ct);
        var swaps = await db.NightRotaSwaps.AsNoTracking().Where(s => s.FamilyId == familyId && s.Night >= tonight && s.Night <= tonight.AddDays(6))
            .ToDictionaryAsync(s => s.Night, s => s.UserId, ct);
        var memberIds = await MemberIdsAsync(familyId, ct);
        var names = await db.Users.AsNoTracking().Where(u => memberIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);

        NightDto Night(DateOnly d)
        {
            var on = rota is { Mode: not NightRotaMode.Off } ? (swaps.TryGetValue(d, out var s) ? s : rota.On(d)) : null;
            return new NightDto(d, on, on is { } id ? names.GetValueOrDefault(id) : null, rota is { Mode: not NightRotaMode.Off } && swaps.ContainsKey(d));
        }

        var nights = Enumerable.Range(0, 7).Select(i => Night(tonight.AddDays(i))).Where(n => parent || n.UserId == me).ToList();
        var tonightDto = Night(tonight);
        if (!parent && tonightDto.UserId != me)
        {
            tonightDto = new NightDto(tonight, null, null, false);
        }

        var wakes = new List<NightWakesDto>();
        if (parent)
        {
            var from = now.AddDays(-7);
            var feeds = await db.FeedingEntries.AsNoTracking().Where(e => e.FamilyId == familyId && e.At >= from && e.ByUserId != null)
                .Select(e => new { e.ByUserId, e.At }).ToListAsync(ct);
            var diapers = await db.DiaperEntries.AsNoTracking().Where(e => e.FamilyId == familyId && e.At >= from && e.ByUserId != null)
                .Select(e => new { e.ByUserId, e.At }).ToListAsync(ct);
            wakes = feeds.Concat(diapers).Where(e => Hally.Domain.Feeding.NightRota.IsNight(FamilyTimeZone.ToFamilyTime(e.At, tz).DateTime))
                .GroupBy(e => e.ByUserId!.Value).Where(g => names.ContainsKey(g.Key))
                .Select(g => new NightWakesDto(g.Key, names[g.Key], g.Count())).OrderByDescending(w => w.Count).ToList();
        }

        var mode = rota?.Mode ?? NightRotaMode.Off;
        return new NightRotaDto(mode.ToString(), parent ? rota?.People ?? [] : [], rota?.StartsOn ?? tonight,
            parent && rota is { ByDay.Count: 7 } ? rota.ByDay.Select(d => d == Guid.Empty ? (Guid?)null : d).ToList() : [],
            (rota?.RemindAt ?? new TimeOnly(22, 0)).ToString("HH:mm"), tonightDto, nights, wakes,
            parent ? names.Select(n => new NightPersonDto(n.Key, n.Value)).OrderBy(p => p.Name).ToList() : [], parent);
    }
}

/// <summary>"Bu gece sıra sende": once a night, from the rota's reminder time, to whoever has the night.</summary>
public class NightRotaJob(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock)
{
    public async Task<int> RunAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var rotas = await db.NightRotas.AsNoTracking().Where(r => r.Mode != NightRotaMode.Off).ToListAsync(ct);
        var added = 0;
        foreach (var rota in rotas)
        {
            var tz = await db.Families.AsNoTracking().Where(f => f.Id == rota.FamilyId).Select(f => f.TimeZoneId).FirstAsync(ct);
            var local = FamilyTimeZone.ToFamilyTime(now, tz).DateTime;
            var time = TimeOnly.FromDateTime(local);
            if (time < rota.RemindAt || time > rota.RemindAt.AddHours(3) || local.Hour < 12)
            {
                continue;
            }

            var night = DateOnly.FromDateTime(local);
            var swap = await db.NightRotaSwaps.AsNoTracking().Where(s => s.FamilyId == rota.FamilyId && s.Night == night).Select(s => (Guid?)s.UserId)
                .FirstOrDefaultAsync(ct);
            var userId = swap ?? rota.On(night);
            var member = userId is null ? null : await db.FamilyMembers.AsNoTracking().FirstOrDefaultAsync(m => m.FamilyId == rota.FamilyId && m.UserId == userId, ct);
            if (member is null || !member.HasAccess(now))
            {
                continue;
            }

            var locale = await db.Users.AsNoTracking().Where(u => u.Id == member.UserId).Select(u => u.Locale).FirstAsync(ct);
            if (await publisher.AddAsync(member.UserId, rota.FamilyId, NotificationKind.NightTurn, Texts.Get(locale, "night.turn.title"),
                    Texts.Get(locale, "night.turn.body"), null, null, $"night:turn:{rota.FamilyId:N}:{night:yyyyMMdd}", ct))
            {
                added++;
            }
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return added;
    }
}
