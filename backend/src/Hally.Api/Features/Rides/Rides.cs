using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Events;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Domain.Planning;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Rides;

public record RideHolderDto(Guid UserId, string Name, bool Caregiver);

/// <summary>One occurrence of a child's timed event with its two legs. A null leg is still open.</summary>
public record RideSlotDto(
    Guid EventId,
    string Title,
    DateTimeOffset StartsAt,
    DateTimeOffset? EndsAt,
    string? Location,
    IReadOnlyList<Guid> ChildIds,
    DateOnly Day,
    RideHolderDto? DropOff,
    RideHolderDto? PickUp);

/// <param name="UserId">Who takes the leg; null means the caller ("Ben alırım").</param>
public record AssignRideRequest(Guid? UserId = null);

/// <param name="Day">The occurrence day; null is tomorrow in the family's time zone (the evening alert's day).</param>
public record ClaimRidesRequest(DateOnly? Day = null);

public record RidesOffRequest(bool Off);

/// <summary>
/// "Kim götürecek?": who takes a child to each timed, child-tagged event and who brings them back. Anyone in the
/// family can take a leg for themselves ("Ben alırım"); parents can also give it to someone else or clear it. The
/// evening before, parents hear about events with an open leg.
/// </summary>
public class RideService(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock)
{
    /// <summary>Family-local hour of the "götüren yok" alert for tomorrow.</summary>
    public const int AlertHour = 18;

    public const int MaxRangeDays = 14;

    public async Task<IReadOnlyList<RideSlotDto>> ListAsync(Guid familyId, DateOnly from, DateOnly to, FamilyAccessInfo access, CancellationToken ct)
    {
        if (to < from || to.DayNumber - from.DayNumber > MaxRangeDays)
        {
            throw new DomainException("ride.range_invalid", $"Ask for at most {MaxRangeDays} days.");
        }

        var tz = await db.FamilyTimeZoneAsync(familyId, ct);
        var slots = await SlotsAsync(familyId, from, to, tz, ct);
        return slots.Where(s => access.SeesTagged(s.ChildIds)).ToList();
    }

    public async Task<RideSlotDto> AssignAsync(Guid familyId, Guid eventId, DateOnly day, RideLeg leg, Guid? userId, Guid callerId, FamilyAccessInfo access, CancellationToken ct)
    {
        var target = userId ?? callerId;
        if (!access.IsParent && target != callerId)
        {
            throw new ForbiddenException("ride.only_self", "Caregivers can only take a ride themselves.");
        }

        if (!await db.FamilyMembers.AnyAsync(m => m.FamilyId == familyId && m.UserId == target, ct))
        {
            throw new DomainException("ride.not_a_member", "That person is not in this family.");
        }

        var (evt, tz) = await OccurrenceAsync(familyId, eventId, day, access, ct);
        var now = clock.GetUtcNow();
        var ride = await db.EventRides.FirstOrDefaultAsync(r => r.EventId == eventId && r.Day == day && r.Leg == leg, ct);
        var changed = ride is null || ride.UserId != target;
        if (ride is null)
        {
            db.EventRides.Add(new EventRide(familyId, eventId, day, leg, target, callerId, now));
        }
        else
        {
            ride.Assign(target, callerId, now);
        }

        await db.SaveChangesAsync(ct);
        if (changed)
        {
            await AnnounceAsync(familyId, evt, leg, target, callerId, tz, now, ct);
        }

        return (await SlotsAsync(familyId, day, day, tz, ct)).First(s => s.EventId == eventId);
    }

    /// <summary>"Ben alırım" from the evening alert: the caller takes every open leg of that day's occurrence.</summary>
    public async Task<RideSlotDto> ClaimOpenAsync(Guid familyId, Guid eventId, DateOnly? day, Guid callerId, FamilyAccessInfo access, CancellationToken ct)
    {
        var tz = await db.FamilyTimeZoneAsync(familyId, ct);
        var date = day ?? FamilyTimeZone.LocalDate(clock.GetUtcNow(), tz).AddDays(1);
        var (evt, _) = await OccurrenceAsync(familyId, eventId, date, access, ct);
        var taken = await db.EventRides.Where(r => r.EventId == eventId && r.Day == date).Select(r => r.Leg).ToListAsync(ct);
        var now = clock.GetUtcNow();
        var open = Enum.GetValues<RideLeg>().Except(taken).ToList();
        foreach (var leg in open)
        {
            db.EventRides.Add(new EventRide(familyId, eventId, date, leg, callerId, callerId, now));
        }

        await db.SaveChangesAsync(ct);
        foreach (var leg in open)
        {
            await AnnounceAsync(familyId, evt, leg, callerId, callerId, tz, now, ct);
        }

        return (await SlotsAsync(familyId, date, date, tz, ct)).First(s => s.EventId == eventId);
    }

    /// <summary>Clears a leg. Parents can clear any; others only their own.</summary>
    public async Task ClearAsync(Guid familyId, Guid eventId, DateOnly day, RideLeg leg, Guid callerId, FamilyAccessInfo access, CancellationToken ct)
    {
        var ride = await db.EventRides.FirstOrDefaultAsync(r => r.FamilyId == familyId && r.EventId == eventId && r.Day == day && r.Leg == leg, ct);
        if (ride is null)
        {
            return;
        }

        if (!access.IsParent && ride.UserId != callerId)
        {
            throw new ForbiddenException("ride.only_self", "Caregivers can only clear their own ride.");
        }

        db.EventRides.Remove(ride);
        await db.SaveChangesAsync(ct);
    }

    public async Task SetOffAsync(Guid familyId, Guid eventId, bool off, CancellationToken ct)
    {
        var evt = await db.Events.FirstOrDefaultAsync(e => e.Id == eventId && e.FamilyId == familyId, ct)
                  ?? throw new NotFoundException("event.not_found", "Event not found.");
        evt.SetRidesOff(off);
        await db.SaveChangesAsync(ct);
    }

    /// <summary>
    /// Every 15 minutes: from <see cref="AlertHour"/> family time, parents hear about tomorrow's child events that
    /// still have an open leg. One alert per event, day and parent.
    /// </summary>
    public async Task<int> AlertAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var soon = now.AddDays(3);
        var familyIds = await db.Events.AsNoTracking()
            .Where(e => !e.AllDay && !e.RidesOff && e.ChildIds.Count > 0
                        && ((e.StartsAt >= now && e.StartsAt < soon) || e.Repeat != EventRepeat.None))
            .Select(e => e.FamilyId).Distinct().ToListAsync(ct);
        if (familyIds.Count == 0)
        {
            return 0;
        }

        var families = await db.Families.AsNoTracking().Where(f => familyIds.Contains(f.Id)).Select(f => new { f.Id, f.TimeZoneId }).ToListAsync(ct);
        var parents = (await db.FamilyMembers.AsNoTracking().Where(m => familyIds.Contains(m.FamilyId) && m.Role != FamilyRole.Caregiver)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { m.FamilyId, u.Id, u.Locale }).ToListAsync(ct))
            .ToLookup(p => p.FamilyId);
        var added = 0;
        foreach (var family in families)
        {
            var local = FamilyTimeZone.ToFamilyTime(now, family.TimeZoneId);
            if (local.Hour < AlertHour)
            {
                continue;
            }

            var tomorrow = DateOnly.FromDateTime(local.DateTime).AddDays(1);
            var open = (await SlotsAsync(family.Id, tomorrow, tomorrow, family.TimeZoneId, ct)).Where(s => s.DropOff is null || s.PickUp is null).ToList();
            if (open.Count == 0)
            {
                continue;
            }

            var names = await ChildNamesAsync(open.SelectMany(s => s.ChildIds), ct);
            foreach (var slot in open)
            {
                foreach (var p in parents[family.Id])
                {
                    var (title, body) = RideTexts.Missing(p.Locale, slot, names, family.TimeZoneId);
                    if (await publisher.AddAsync(p.Id, family.Id, NotificationKind.RideMissing, title, body, ReminderTarget.Event, slot.EventId,
                            $"ride-missing:{slot.EventId:N}:{slot.Day:yyyyMMdd}:{p.Id:N}", ct))
                    {
                        added++;
                    }
                }
            }
        }

        if (added > 0)
        {
            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }

        return added;
    }

    private async Task<(CalendarEvent Occurrence, string Tz)> OccurrenceAsync(Guid familyId, Guid eventId, DateOnly day, FamilyAccessInfo access, CancellationToken ct)
    {
        var tz = await db.FamilyTimeZoneAsync(familyId, ct);
        var occurrence = (await db.EventsInRangeAsync(familyId, FamilyTimeZone.StartOfDay(day, tz), FamilyTimeZone.StartOfDay(day.AddDays(1), tz), tz, ct))
            .FirstOrDefault(e => e.Id == eventId && DateOnly.FromDateTime(FamilyTimeZone.ToFamilyTime(e.StartsAt, tz).DateTime) == day);
        if (occurrence is null || !access.SeesTagged(occurrence.ChildIds))
        {
            throw new NotFoundException("ride.not_found", "No such event on that day.");
        }

        if (!occurrence.NeedsRides)
        {
            throw new DomainException("ride.not_needed", "This event does not need rides.");
        }

        return (occurrence, tz);
    }

    private async Task<List<RideSlotDto>> SlotsAsync(Guid familyId, DateOnly from, DateOnly to, string tz, CancellationToken ct)
    {
        var events = (await db.EventsInRangeAsync(familyId, FamilyTimeZone.StartOfDay(from, tz), FamilyTimeZone.StartOfDay(to.AddDays(1), tz), tz, ct))
            .Where(e => e.NeedsRides)
            .Select(e => (Event: e, Day: DateOnly.FromDateTime(FamilyTimeZone.ToFamilyTime(e.StartsAt, tz).DateTime)))
            .Where(x => x.Day >= from && x.Day <= to)
            .ToList();
        if (events.Count == 0)
        {
            return [];
        }

        // An exam's event is at school during lessons: nobody needs to drive there.
        var ids = events.Select(x => x.Event.Id).Distinct().ToList();
        var exams = await db.Exams.AsNoTracking().Where(x => x.EventId != null && ids.Contains(x.EventId.Value)).Select(x => x.EventId!.Value).ToListAsync(ct);
        events = events.Where(x => !exams.Contains(x.Event.Id)).ToList();
        ids = ids.Except(exams).ToList();
        var rides = await db.EventRides.AsNoTracking().Where(r => ids.Contains(r.EventId) && r.Day >= from && r.Day <= to).ToListAsync(ct);
        var userIds = rides.Select(r => r.UserId).Distinct().ToList();
        var holders = await db.Users.AsNoTracking().Where(u => userIds.Contains(u.Id))
            .Join(db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId), u => u.Id, m => m.UserId,
                (u, m) => new RideHolderDto(u.Id, u.DisplayName, m.Role == FamilyRole.Caregiver))
            .ToDictionaryAsync(h => h.UserId, ct);
        RideHolderDto? Holder(Guid eventId, DateOnly day, RideLeg leg) =>
            rides.FirstOrDefault(r => r.EventId == eventId && r.Day == day && r.Leg == leg) is { } r ? holders.GetValueOrDefault(r.UserId) : null;

        return events.Select(x => new RideSlotDto(x.Event.Id, x.Event.Title, x.Event.StartsAt, x.Event.EndsAt, x.Event.Location, x.Event.ChildIds, x.Day,
            Holder(x.Event.Id, x.Day, RideLeg.DropOff), Holder(x.Event.Id, x.Day, RideLeg.PickUp))).ToList();
    }

    private Task<Dictionary<Guid, string>> ChildNamesAsync(IEnumerable<Guid> ids, CancellationToken ct)
    {
        var list = ids.Distinct().ToList();
        return db.Children.AsNoTracking().Where(c => list.Contains(c.Id)).ToDictionaryAsync(c => c.Id, c => c.FirstName, ct);
    }

    /// <summary>"Güler götürecek" to the parents and to whoever got the ride, except the person who set it.</summary>
    private async Task AnnounceAsync(Guid familyId, CalendarEvent evt, RideLeg leg, Guid holderId, Guid callerId, string tz, DateTimeOffset now, CancellationToken ct)
    {
        var holder = await db.Users.AsNoTracking().Where(u => u.Id == holderId).Select(u => u.DisplayName).FirstAsync(ct);
        var people = await db.FamilyMembers.AsNoTracking().WithAccess(now)
            .Where(m => m.FamilyId == familyId && (m.Role != FamilyRole.Caregiver || m.UserId == holderId) && m.UserId != callerId)
            .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct);
        var added = false;
        foreach (var p in people)
        {
            var (title, body) = RideTexts.Claimed(p.Locale, leg, holder, evt, tz);
            added |= await publisher.AddAsync(p.Id, familyId, NotificationKind.RideClaimed, title, body, ReminderTarget.Event, evt.Id,
                $"ride-claimed:{evt.Id:N}:{evt.StartsAt:yyyyMMddHHmm}:{leg}:{now.UtcTicks}:{p.Id:N}", ct);
        }

        if (added)
        {
            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }
    }
}

public static class RideTexts
{
    public static (string Title, string Body) Missing(string? locale, RideSlotDto slot, IReadOnlyDictionary<Guid, string> children, string tz)
    {
        var lang = Locales.Normalize(locale);
        var time = FamilyTimeZone.ToFamilyTime(slot.StartsAt, tz).ToString("HH:mm", Texts.Culture(lang));
        var key = (slot.DropOff, slot.PickUp) switch
        {
            (null, null) => "ride.missing.both",
            (null, _) => "ride.missing.dropOff",
            _ => "ride.missing.pickUp",
        };
        var names = string.Join(", ", slot.ChildIds.Select(id => children.GetValueOrDefault(id, "")).Where(n => n.Length > 0));
        return (Texts.Get(lang, key, ("title", slot.Title), ("time", time)), Texts.Get(lang, "ride.missing.body", ("children", names)));
    }

    public static (string Title, string Body) Claimed(string? locale, RideLeg leg, string holder, CalendarEvent evt, string tz)
    {
        var lang = Locales.Normalize(locale);
        var culture = Texts.Culture(lang);
        var at = FamilyTimeZone.ToFamilyTime(evt.StartsAt, tz);
        var when = $"{at.ToString("M", culture)} {at.ToString("HH:mm", culture)}";
        return (Texts.Get(lang, leg == RideLeg.DropOff ? "ride.claimed.dropOff" : "ride.claimed.pickUp", ("name", holder)),
            Texts.Get(lang, "ride.claimed.body", ("title", evt.Title), ("when", when)));
    }
}

/// <summary>Everyone in the family can see and take rides for the children they see; parents also assign others.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}")]
public class RidesController(RideService rides) : ControllerBase
{
    /// <param name="from">First family-local day (default today).</param>
    /// <param name="to">Last day, at most 14 days after <paramref name="from"/> (default the same day).</param>
    [CaregiverAllowed]
    [HttpGet("rides")]
    public async Task<ActionResult<IReadOnlyList<RideSlotDto>>> List(Guid familyId, [FromQuery] DateOnly? from, [FromQuery] DateOnly? to, CancellationToken ct)
    {
        if (from is not { } start)
        {
            return Problem(statusCode: 400, title: "'from' is required.", type: "https://hally.app/problems/request.date_invalid");
        }

        return Ok(await rides.ListAsync(familyId, start, to ?? start, HttpContext.Access(), ct));
    }

    [CaregiverAllowed]
    [HttpPut("events/{eventId:guid}/rides/{day}/{leg}")]
    public Task<RideSlotDto> Assign(Guid familyId, Guid eventId, DateOnly day, RideLeg leg, AssignRideRequest request, CancellationToken ct) =>
        rides.AssignAsync(familyId, eventId, day, leg, request.UserId, User.UserId(), HttpContext.Access(), ct);

    [CaregiverAllowed]
    [HttpDelete("events/{eventId:guid}/rides/{day}/{leg}")]
    public async Task<IActionResult> Clear(Guid familyId, Guid eventId, DateOnly day, RideLeg leg, CancellationToken ct)
    {
        await rides.ClearAsync(familyId, eventId, day, leg, User.UserId(), HttpContext.Access(), ct);
        return NoContent();
    }

    /// <summary>"Ben alırım" from the evening alert: take every open leg (tomorrow unless a day is given).</summary>
    [CaregiverAllowed]
    [HttpPost("events/{eventId:guid}/rides/claim")]
    public Task<RideSlotDto> Claim(Guid familyId, Guid eventId, ClaimRidesRequest request, CancellationToken ct) =>
        rides.ClaimOpenAsync(familyId, eventId, request.Day, User.UserId(), HttpContext.Access(), ct);

    /// <summary>"Ulaşım gerekmiyor".</summary>
    [HttpPut("events/{eventId:guid}/rides-off")]
    public async Task<IActionResult> Off(Guid familyId, Guid eventId, RidesOffRequest request, CancellationToken ct)
    {
        await rides.SetOffAsync(familyId, eventId, request.Off, ct);
        return NoContent();
    }
}
