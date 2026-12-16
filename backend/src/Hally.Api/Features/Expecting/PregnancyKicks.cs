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

/// <param name="FeltBy">Others who tapped "Ben de hissettim".</param>
/// <param name="Baby">Twins and more: which baby (0-based); null for "Bilmiyorum".</param>
public record PregnancyKickDto(Guid Id, DateTimeOffset At, string? Note, bool First, IReadOnlyList<Guid> FeltBy, int? Baby = null);

/// <param name="At">When it was felt; now when left out (may be up to a day back, never ahead).</param>
/// <param name="Notify">For the first kick: tell the people who see everything ("Mert'e haber ver").</param>
/// <param name="Baby">Twins and more: which baby moved (0-based); null for "Bilmiyorum".</param>
public record AddPregnancyKickRequest(DateTimeOffset? At = null, string? Note = null, bool Notify = true, int? Baby = null);

public record PregnancyMemoryDto(Guid Id, string Kind, string? Title, DateOnly On, int Week, string? Note, IReadOnlyList<Guid> FeltBy, Guid? KickId = null);

public record AddPregnancyMemoryRequest(string Title, DateOnly On, string? Note = null);

/// <summary>
/// "Kıpırdadı!" and "İlkler": only the pregnant person logs; the people they share everything with read them and can say
/// "Ben de hissettim". Like the pregnancy itself, nothing of this goes to the audit log, and a pregnancy someone does not
/// see is a 404.
/// </summary>
public class PregnancyKickService(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock)
{
    /// <summary>The pattern window: the app shows the last 7 days; at most 14 are served.</summary>
    public const int MaxDays = 14;

    public async Task<IReadOnlyList<PregnancyKickDto>> ListAsync(Guid familyId, Guid id, int days, Guid userId, CancellationToken ct)
    {
        await FindFullAsync(familyId, id, userId, ct);
        var since = clock.GetUtcNow().AddDays(-Math.Clamp(days, 1, MaxDays));
        var kicks = await db.PregnancyKicks.AsNoTracking().Where(k => k.PregnancyId == id && k.At >= since).OrderBy(k => k.At).ToListAsync(ct);
        return kicks.Select(ToDto).ToList();
    }

    public async Task<PregnancyKickDto> AddAsync(Guid familyId, Guid id, AddPregnancyKickRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        if (p.CarrierUserId != userId)
        {
            throw new ForbiddenException("pregnancy.carrier_only", "Only the pregnant person can log this.");
        }

        if (!p.Active)
        {
            throw new DomainException("pregnancy.closed", "This record is closed.");
        }

        var now = clock.GetUtcNow();
        var at = request.At ?? now;
        if (at > now.AddMinutes(5) || at < now.AddDays(-1))
        {
            throw new DomainException("pregnancy.kick_time_invalid", "Check the time.");
        }

        if (request.Baby is { } b && (b < 0 || b >= p.BabyCount || p.BabyCount == 1))
        {
            throw new DomainException("pregnancy.baby_invalid", "Choose which baby.");
        }

        var first = !await db.PregnancyKicks.AnyAsync(k => k.PregnancyId == id, ct);
        var kick = new PregnancyKick(familyId, id, at, request.Note, userId, first, request.Baby);
        db.PregnancyKicks.Add(kick);
        if (first)
        {
            var tz = await db.FamilyTimeZoneAsync(familyId, ct);
            var day = FamilyTimeZone.LocalDate(at, tz);
            db.PregnancyMemories.Add(new PregnancyMemory(familyId, id, PregnancyMemoryKind.FirstKick, null, day, p.Week(day), request.Note, userId, now,
                kick.Id));
            if (request.Notify)
            {
                await NotifyAsync(p, p.FullViewers, "pregnancy.firstKick", NotificationKind.PregnancyFirstKick, userId, ct, baby: kick.Baby);
            }
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return ToDto(kick);
    }

    /// <summary>Undo a mis-tap (the first-kick memory goes with it).</summary>
    public async Task DeleteAsync(Guid familyId, Guid id, Guid kickId, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        if (p.CarrierUserId != userId)
        {
            throw new ForbiddenException("pregnancy.carrier_only", "Only the pregnant person can change this.");
        }

        var kick = await db.PregnancyKicks.FirstOrDefaultAsync(k => k.Id == kickId && k.PregnancyId == id, ct)
                   ?? throw new NotFoundException("pregnancy.kick_not_found", "Not found.");
        db.PregnancyMemories.RemoveRange(await db.PregnancyMemories.Where(m => m.KickId == kickId).ToListAsync(ct));
        db.PregnancyKicks.Remove(kick);
        await db.SaveChangesAsync(ct);
    }

    /// <summary>"Ben de hissettim": someone who sees everything felt it too; the pregnant person hears it.</summary>
    public async Task<PregnancyKickDto> FeltTooAsync(Guid familyId, Guid id, Guid kickId, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        if (p.CarrierUserId == userId)
        {
            throw new DomainException("pregnancy.felt_own", "This is your own record.");
        }

        var kick = await db.PregnancyKicks.FirstOrDefaultAsync(k => k.Id == kickId && k.PregnancyId == id, ct)
                   ?? throw new NotFoundException("pregnancy.kick_not_found", "Not found.");
        if (!kick.FeltBy.Contains(userId))
        {
            kick.FeltToo(userId);
            await NotifyAsync(p, [p.CarrierUserId], "pregnancy.feltToo", NotificationKind.PregnancyFeltToo, userId, ct, kick.Id, kick.Baby);
            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }

        return ToDto(kick);
    }

    public async Task<IReadOnlyList<PregnancyMemoryDto>> MemoriesAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        await FindFullAsync(familyId, id, userId, ct);
        var memories = await db.PregnancyMemories.AsNoTracking().Where(m => m.PregnancyId == id).OrderByDescending(m => m.On).ThenByDescending(m => m.CreatedAt)
            .ToListAsync(ct);
        var kickIds = memories.Where(m => m.KickId != null).Select(m => m.KickId!.Value).ToList();
        var felt = await db.PregnancyKicks.AsNoTracking().Where(k => kickIds.Contains(k.Id)).ToDictionaryAsync(k => k.Id, k => k.FeltBy, ct);
        return memories.Select(m => new PregnancyMemoryDto(m.Id, m.Kind.ToString(), m.Title, m.On, m.Week, m.Note,
            m.KickId is { } k && felt.TryGetValue(k, out var f) ? f : [], m.KickId)).ToList();
    }

    public async Task<PregnancyMemoryDto> AddMemoryAsync(Guid familyId, Guid id, AddPregnancyMemoryRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        if (p.CarrierUserId != userId)
        {
            throw new ForbiddenException("pregnancy.carrier_only", "Only the pregnant person can change this.");
        }

        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), await db.FamilyTimeZoneAsync(familyId, ct));
        if (request.On > today || request.On < p.DueDate.AddDays(-Pregnancy.TermDays))
        {
            throw new DomainException("pregnancy.memory_date_invalid", "Check the date.");
        }

        var m = new PregnancyMemory(familyId, id, PregnancyMemoryKind.Custom, request.Title, request.On, p.Week(request.On), request.Note, userId,
            clock.GetUtcNow());
        db.PregnancyMemories.Add(m);
        await db.SaveChangesAsync(ct);
        return new PregnancyMemoryDto(m.Id, m.Kind.ToString(), m.Title, m.On, m.Week, m.Note, []);
    }

    public async Task DeleteMemoryAsync(Guid familyId, Guid id, Guid memoryId, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        if (p.CarrierUserId != userId)
        {
            throw new ForbiddenException("pregnancy.carrier_only", "Only the pregnant person can change this.");
        }

        var m = await db.PregnancyMemories.FirstOrDefaultAsync(x => x.Id == memoryId && x.PregnancyId == id, ct)
                ?? throw new NotFoundException("pregnancy.memory_not_found", "Not found.");
        db.PregnancyMemories.Remove(m);
        await db.SaveChangesAsync(ct);
    }

    private async Task NotifyAsync(Pregnancy p, IEnumerable<Guid> to, string key, NotificationKind kind, Guid by, CancellationToken ct, Guid? stamp = null, int? baby = null)
    {
        var ids = to.Where(u => u != by).ToList();
        if (ids.Count == 0)
        {
            return;
        }

        var byName = await db.Users.AsNoTracking().Where(u => u.Id == by).Select(u => u.DisplayName).FirstAsync(ct);
        foreach (var u in await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).Select(u => new { u.Id, u.Locale }).ToListAsync(ct))
        {
            // Twins: the baby who moved, when the pregnant person knew which; otherwise "Bebeğimiz".
            var name = (baby is { } b ? p.NicknameOf(b) : p.BabyCount == 1 ? p.Nickname : null) ?? Texts.Get(u.Locale, "pregnancy.ourBaby");
            await publisher.AddAsync(u.Id, p.FamilyId, kind, Texts.Get(u.Locale, $"{key}.title", ("baby", name), ("by", byName)),
                Texts.Get(u.Locale, $"{key}.body", ("baby", name), ("by", byName)), null, p.Id, $"{key}:{p.Id:N}:{stamp ?? p.Id:N}:{u.Id:N}", ct);
        }
    }

    /// <summary>Kicks and memories are for the pregnant person and those who see everything.</summary>
    private async Task<Pregnancy> FindFullAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await db.Pregnancies.AsNoTracking().FirstOrDefaultAsync(x => x.Id == id && x.FamilyId == familyId, ct);
        return p is not null && p.ViewOf(userId) == PregnancyView.Full ? p : throw new NotFoundException("pregnancy.not_found", "Not found.");
    }

    private static PregnancyKickDto ToDto(PregnancyKick k) => new(k.Id, k.At, k.Note, k.First, k.FeltBy, k.Baby);
}

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/pregnancies/{id:guid}")]
public class PregnancyKicksController(PregnancyKickService kicks) : ControllerBase
{
    [HttpGet("kicks")]
    public Task<IReadOnlyList<PregnancyKickDto>> List(Guid familyId, Guid id, [FromQuery] int days, CancellationToken ct) =>
        kicks.ListAsync(familyId, id, days == 0 ? 7 : days, User.UserId(), ct);

    [HttpPost("kicks")]
    [Idempotent]
    [ProducesResponseType<PregnancyKickDto>(201)]
    public async Task<IActionResult> Add(Guid familyId, Guid id, AddPregnancyKickRequest request, CancellationToken ct) =>
        StatusCode(201, await kicks.AddAsync(familyId, id, request, User.UserId(), ct));

    [HttpDelete("kicks/{kickId:guid}")]
    public async Task<IActionResult> Delete(Guid familyId, Guid id, Guid kickId, CancellationToken ct)
    {
        await kicks.DeleteAsync(familyId, id, kickId, User.UserId(), ct);
        return NoContent();
    }

    [HttpPost("kicks/{kickId:guid}/felt")]
    public Task<PregnancyKickDto> FeltToo(Guid familyId, Guid id, Guid kickId, CancellationToken ct) =>
        kicks.FeltTooAsync(familyId, id, kickId, User.UserId(), ct);

    [HttpGet("memories")]
    public Task<IReadOnlyList<PregnancyMemoryDto>> Memories(Guid familyId, Guid id, CancellationToken ct) =>
        kicks.MemoriesAsync(familyId, id, User.UserId(), ct);

    [HttpPost("memories")]
    [ProducesResponseType<PregnancyMemoryDto>(201)]
    public async Task<IActionResult> AddMemory(Guid familyId, Guid id, AddPregnancyMemoryRequest request, CancellationToken ct) =>
        StatusCode(201, await kicks.AddMemoryAsync(familyId, id, request, User.UserId(), ct));

    [HttpDelete("memories/{memoryId:guid}")]
    public async Task<IActionResult> DeleteMemory(Guid familyId, Guid id, Guid memoryId, CancellationToken ct)
    {
        await kicks.DeleteMemoryAsync(familyId, id, memoryId, User.UserId(), ct);
        return NoContent();
    }
}
