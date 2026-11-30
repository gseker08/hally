using FluentValidation;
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

namespace Hally.Api.Features.SpecialDays;

/// <param name="Name">The child's first name for a child's day, otherwise the title.</param>
/// <param name="NextDate">The next time the day comes round (today counts).</param>
/// <param name="DaysLeft">Family-local days until <paramref name="NextDate"/>; 0 is today.</param>
/// <param name="Turning">Age or anniversary number on <paramref name="NextDate"/>; null without a year.</param>
public record SpecialDayDto(
    Guid Id,
    SpecialDayKind Kind,
    string Name,
    string? Title,
    Guid? ChildId,
    int Month,
    int Day,
    int? Year,
    DateOnly NextDate,
    int DaysLeft,
    int? Turning,
    bool ParentsOnly,
    bool RemindWeekBefore,
    bool RemindDayBefore,
    bool RemindOnDay);

/// <param name="Year">Optional. For a child left empty, the child's birth year is used.</param>
public record SpecialDayRequest(
    SpecialDayKind Kind,
    string? Title,
    Guid? ChildId,
    int Month,
    int Day,
    int? Year = null,
    bool ParentsOnly = false,
    bool RemindWeekBefore = true,
    bool RemindDayBefore = true,
    bool RemindOnDay = true);

public class SpecialDayRequestValidator : AbstractValidator<SpecialDayRequest>
{
    public SpecialDayRequestValidator()
    {
        RuleFor(x => x.Kind).IsInEnum();
        RuleFor(x => x.Title).MaximumLength(SpecialDay.MaxTitle);
        RuleFor(x => x.Month).InclusiveBetween(1, 12);
        RuleFor(x => x.Day).InclusiveBetween(1, 31);
    }
}

/// <summary>
/// Özel günler: yearly birthdays and anniversaries with a countdown. Parents add and edit them; caregivers, relatives
/// and the child's phone see the ones not marked "Sadece ebeveynler". Parents get reminders a week before, the day
/// before and in the morning of the day (each can be turned off).
/// </summary>
public class SpecialDayService(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock)
{
    /// <summary>The child's phone shows days this far ahead.</summary>
    public const int ChildAheadDays = 30;

    public async Task<IReadOnlyList<SpecialDayDto>> ListAsync(Guid familyId, FamilyAccessInfo access, CancellationToken ct)
    {
        var days = await db.SpecialDays.AsNoTracking().Where(d => d.FamilyId == familyId).ToListAsync(ct);
        days = days.Where(d => Sees(access, d)).ToList();
        return await ToDtosAsync(familyId, days, ct);
    }

    public async Task<SpecialDayDto> SaveAsync(Guid familyId, Guid? id, SpecialDayRequest request, Guid userId, CancellationToken ct)
    {
        var tz = await db.FamilyTimeZoneAsync(familyId, ct);
        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, tz);
        var year = request.Year;
        if (request.ChildId is { } childId)
        {
            var child = await db.Children.AsNoTracking().FirstOrDefaultAsync(c => c.Id == childId && c.FamilyId == familyId, ct)
                        ?? throw new DomainException("special_day.child_not_in_family", "The child does not belong to this family.");
            if (request.Kind == SpecialDayKind.Birthday)
            {
                year ??= child.BirthYear;
            }
        }

        SpecialDay day;
        if (id is { } existing)
        {
            day = await db.SpecialDays.FirstOrDefaultAsync(d => d.Id == existing && d.FamilyId == familyId, ct)
                  ?? throw new NotFoundException("special_day.not_found", "Special day not found.");
        }
        else
        {
            if (await db.SpecialDays.CountAsync(d => d.FamilyId == familyId, ct) >= SpecialDay.MaxPerFamily)
            {
                throw new DomainException("special_day.too_many", "This family has too many special days.");
            }

            day = new SpecialDay(familyId, userId, now);
            db.SpecialDays.Add(day);
        }

        day.Update(request.Kind, request.Title, request.ChildId, request.Month, request.Day, year, request.ParentsOnly,
            request.RemindWeekBefore, request.RemindDayBefore, request.RemindOnDay, today);
        db.AuditEntries.Add(new AuditEntry
        {
            FamilyId = familyId,
            ActorUserId = userId,
            Action = id is null ? "special_day.created" : "special_day.updated",
            EntityType = "special_day",
            EntityId = day.Id,
            At = now,
        });
        await db.SaveChangesAsync(ct);
        return (await ToDtosAsync(familyId, [day], ct))[0];
    }

    public async Task DeleteAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var day = await db.SpecialDays.FirstOrDefaultAsync(d => d.Id == id && d.FamilyId == familyId, ct)
                  ?? throw new NotFoundException("special_day.not_found", "Special day not found.");
        db.SpecialDays.Remove(day);
        db.AuditEntries.Add(new AuditEntry { FamilyId = familyId, ActorUserId = userId, Action = "special_day.deleted", EntityType = "special_day", EntityId = id, At = clock.GetUtcNow() });
        await db.SaveChangesAsync(ct);
    }

    /// <summary>The child's phone (in child mode's home): days in the next month that are not a parents' surprise.</summary>
    public async Task<IReadOnlyList<SpecialDayDto>> ForChildAsync(Guid familyId, CancellationToken ct)
    {
        var days = await db.SpecialDays.AsNoTracking().Where(d => d.FamilyId == familyId && !d.ParentsOnly).ToListAsync(ct);
        return (await ToDtosAsync(familyId, days, ct)).Where(d => d.DaysLeft <= ChildAheadDays).ToList();
    }

    /// <summary>
    /// Every 15 minutes: from <see cref="SpecialDay.ReminderHour"/> family time, a note to the parents a week before,
    /// the day before and on the day, as each day asks. The dedup key keeps it to one per day, parent and date.
    /// </summary>
    public async Task<int> RemindAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var utcToday = DateOnly.FromDateTime(now.UtcDateTime);

        // Family-local "today" is within a day of UTC, so candidates are days falling 6-8, 0-2 or -1-1 days ahead.
        var dates = new[] { -1, 0, 1, 2, 6, 7, 8 }.Select(o => utcToday.AddDays(o)).ToList();
        var keys = dates.Select(d => d.Month * 100 + d.Day).Distinct().ToList();
        var leap = dates.Any(d => d.Month == 2 && d.Day == 28 && !DateTime.IsLeapYear(d.Year));
        var days = await db.SpecialDays.AsNoTracking()
            .Where(d => keys.Contains(d.Month * 100 + d.Day) || (leap && d.Month == 2 && d.Day == 29))
            .ToListAsync(ct);
        if (days.Count == 0)
        {
            return 0;
        }

        var familyIds = days.Select(d => d.FamilyId).Distinct().ToList();
        var zones = await db.Families.AsNoTracking().Where(f => familyIds.Contains(f.Id)).ToDictionaryAsync(f => f.Id, f => f.TimeZoneId, ct);
        var childIds = days.Where(d => d.ChildId != null).Select(d => d.ChildId!.Value).Distinct().ToList();
        var names = await db.Children.AsNoTracking().Where(c => childIds.Contains(c.Id)).ToDictionaryAsync(c => c.Id, c => c.FirstName, ct);
        var parents = (await db.FamilyMembers.AsNoTracking().Where(m => familyIds.Contains(m.FamilyId) && m.Role != FamilyRole.Caregiver)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { m.FamilyId, u.Id, u.Locale }).ToListAsync(ct))
            .ToLookup(p => p.FamilyId);
        var added = 0;
        foreach (var day in days)
        {
            var local = FamilyTimeZone.ToFamilyTime(now, zones[day.FamilyId]);
            if (local.Hour < SpecialDay.ReminderHour)
            {
                continue;
            }

            var today = DateOnly.FromDateTime(local.DateTime);
            var next = day.NextDate(today);
            var left = next.DayNumber - today.DayNumber;
            if (!day.RemindsAt(left))
            {
                continue;
            }

            var name = NameOf(day, names);
            foreach (var p in parents[day.FamilyId])
            {
                var (title, body) = SpecialDayTexts.Reminder(p.Locale, day.Kind, name, left, day.Turning(next));
                if (await publisher.AddAsync(p.Id, day.FamilyId, NotificationKind.SpecialDay, title, body, null, day.Id,
                        $"special-day:{day.Id:N}:{next:yyyyMMdd}:{left}:{p.Id:N}", ct))
                {
                    added++;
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

    private static bool Sees(FamilyAccessInfo access, SpecialDay day) =>
        access.IsParent || (!day.ParentsOnly && (day.ChildId is not { } c || access.SeesChild(c)));

    private static string NameOf(SpecialDay day, IReadOnlyDictionary<Guid, string> children) =>
        day.Title ?? (day.ChildId is { } c ? children.GetValueOrDefault(c, "") : "");

    private async Task<List<SpecialDayDto>> ToDtosAsync(Guid familyId, List<SpecialDay> days, CancellationToken ct)
    {
        var tz = await db.FamilyTimeZoneAsync(familyId, ct);
        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), tz);
        var childIds = days.Where(d => d.ChildId != null).Select(d => d.ChildId!.Value).Distinct().ToList();
        var names = await db.Children.AsNoTracking().Where(c => childIds.Contains(c.Id)).ToDictionaryAsync(c => c.Id, c => c.FirstName, ct);
        return days.Select(d =>
            {
                var next = d.NextDate(today);
                return new SpecialDayDto(d.Id, d.Kind, NameOf(d, names), d.Title, d.ChildId, d.Month, d.Day, d.Year, next, next.DayNumber - today.DayNumber,
                    d.Turning(next), d.ParentsOnly, d.RemindWeekBefore, d.RemindDayBefore, d.RemindOnDay);
            })
            .OrderBy(d => d.DaysLeft).ThenBy(d => d.Name, StringComparer.Ordinal).ToList();
    }
}

public static class SpecialDayTexts
{
    public static (string Title, string Body) Reminder(string? locale, SpecialDayKind kind, string name, int daysLeft, int? turning)
    {
        var lang = Locales.Normalize(locale);
        var title = Texts.Get(lang, kind switch
        {
            SpecialDayKind.Birthday => "specialDay.title.birthday",
            SpecialDayKind.Anniversary => "specialDay.title.anniversary",
            _ => "specialDay.title.other",
        }, ("name", name));
        var when = Texts.Get(lang, daysLeft switch
        {
            0 => "specialDay.today",
            1 => "specialDay.tomorrow",
            _ => "specialDay.week",
        });
        var extra = turning is { } n && n > 0 && kind != SpecialDayKind.Other
            ? " " + Texts.Get(lang, kind == SpecialDayKind.Birthday ? "specialDay.age" : "specialDay.years", ("years", n))
            : "";
        return (title, when + extra);
    }
}

/// <summary>Parents add and edit; caregivers and relatives see the days that are not a surprise.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/special-days")]
public class SpecialDaysController(SpecialDayService days) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet]
    public Task<IReadOnlyList<SpecialDayDto>> List(Guid familyId, CancellationToken ct) => days.ListAsync(familyId, HttpContext.Access(), ct);

    [HttpPost]
    [ProducesResponseType<SpecialDayDto>(201)]
    public async Task<IActionResult> Create(Guid familyId, SpecialDayRequest request, CancellationToken ct) =>
        StatusCode(201, await days.SaveAsync(familyId, null, request, User.UserId(), ct));

    [HttpPut("{id:guid}")]
    public Task<SpecialDayDto> Update(Guid familyId, Guid id, SpecialDayRequest request, CancellationToken ct) =>
        days.SaveAsync(familyId, id, request, User.UserId(), ct);

    [HttpDelete("{id:guid}")]
    public async Task<IActionResult> Delete(Guid familyId, Guid id, CancellationToken ct)
    {
        await days.DeleteAsync(familyId, id, User.UserId(), ct);
        return NoContent();
    }
}
