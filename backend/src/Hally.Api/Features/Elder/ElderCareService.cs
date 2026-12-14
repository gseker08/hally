using Hally.Api.Common;
using Hally.Api.Features.ChildMode;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Mood;
using Hally.Domain.Notifications;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using MoodValue = Hally.Domain.Mood.Mood;

namespace Hally.Api.Features.Elder;

/// <param name="Handled">"Güler ilgileniyor": who took it, or null while every phone still rings.</param>
public record HelpCallDto(Guid Id, Guid PersonId, string PersonName, DateTimeOffset CreatedAt, double? Latitude, double? Longitude, double? Accuracy,
    int? Battery, Guid? HandledByUserId, string? HandledByName, DateTimeOffset? HandledAt);

/// <param name="CheckInBy">"HH:mm", or null when the daily check-in is off.</param>
/// <param name="CheckedInAt">Today's "İyiyim", or null.</param>
/// <param name="CheckedInByName">Who wrote "Konuştum, iyi"; null when the person pressed it themselves.</param>
/// <param name="Late">Past the check-in time (plus the grace period) and still no "İyiyim" today.</param>
/// <param name="HasEasyPhone">A phone in Kolay mod is paired for this person.</param>
/// <param name="Mood">Today's "Bugün nasılsın?" answer (Good, Okay or Unwell); null when not answered or when the caller may
/// not see health data.</param>
/// <param name="MoodReasons">Pain, Tired, Down, Lonely (after "İyi değilim").</param>
/// <param name="MoodAt">When the answer was last given or changed.</param>
public record ElderStatusDto(Guid PersonId, string FirstName, string? CheckInBy, DateTimeOffset? CheckedInAt, string? CheckedInByName, bool Late,
    bool HasEasyPhone, HelpCallDto? ActiveHelp, string? Mood = null, IReadOnlyList<string>? MoodReasons = null, DateTimeOffset? MoodAt = null);

public static class ElderTexts
{
    public static string First(string name) => name.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? name;
}

/// <summary>Daily check-in ("İyiyim") and help calls ("Yardım") for relatives in the family's care.</summary>
public class ElderCareService(HallyDbContext db, NotificationPublisher publisher, ChildDevicePush devicePush, TimeProvider clock)
{
    /// <summary>The family is told this long after the check-in time when nobody said "İyiyim".</summary>
    public static readonly TimeSpan Grace = TimeSpan.FromMinutes(30);

    /// <summary>Adults who look after this person: parents and members, plus caregivers whose access is current and
    /// whose list includes the person. Never a child's phone.</summary>
    public async Task<List<(Guid Id, string Locale)>> WatchersAsync(Guid familyId, Guid personId, Guid? except, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.UserId != except).ToListAsync(ct);
        var ids = members.Where(m => m.Role != FamilyRole.Caregiver || (m.HasAccess(now) && (m.ChildIds.Count == 0 || m.ChildIds.Contains(personId))))
            .Select(m => m.UserId).ToList();
        var users = await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).Select(u => new { u.Id, u.Locale }).ToListAsync(ct);
        return users.Select(u => (u.Id, u.Locale)).ToList();
    }

    /// <summary>Adults who may see this person's health data (mood): parents, and caregivers or relatives with the health
    /// permission whose access is current and whose list includes the person.</summary>
    public async Task<List<(Guid Id, string Locale)>> HealthWatchersAsync(Guid familyId, Guid personId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).ToListAsync(ct);
        var ids = members.Where(m => m.Role != FamilyRole.Caregiver
                                     || (m.CanSeeHealth && m.HasAccess(now) && (m.ChildIds.Count == 0 || m.ChildIds.Contains(personId))))
            .Select(m => m.UserId).ToList();
        var users = await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).Select(u => new { u.Id, u.Locale }).ToListAsync(ct);
        return users.Select(u => (u.Id, u.Locale)).ToList();
    }

    /// <summary>
    /// "Bugün nasılsın?" from Kolay mod. Any answer is also today's "İyiyim" check-in, so nobody is told the person did not
    /// check in. The first "İyi değilim" of the day sends an orange notice to adults who may see health data; "İyiyim" and
    /// "Eh işte" stay quiet (they show on Today). Answering again changes the answer.
    /// </summary>
    public async Task<MoodCheck> SetMoodAsync(Child person, MoodValue mood, IReadOnlyCollection<MoodReason> reasons, CancellationToken ct)
    {
        if (!MoodCheck.ElderMoods.Contains(mood))
        {
            throw new DomainException("mood.invalid", $"Unknown value '{mood}'.");
        }

        if (reasons.Any(r => !MoodCheck.ElderReasons.Contains(r)))
        {
            throw new DomainException("mood.reason_invalid", "Unknown reason.");
        }

        var now = clock.GetUtcNow();
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == person.FamilyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var day = FamilyTimeZone.LocalDate(now, tz);
        var check = await db.MoodChecks.FirstOrDefaultAsync(m => m.ChildId == person.Id && m.Day == day, ct);
        var wasUnwell = check?.Mood == MoodValue.Unwell;
        if (check is null)
        {
            check = new MoodCheck(person.FamilyId, person.Id, day, now);
            db.MoodChecks.Add(check);
        }

        check.Answer(mood, mood == MoodValue.Unwell ? reasons : [], now);
        if (mood == MoodValue.Unwell && !wasUnwell)
        {
            var reason = check.Reasons.Count > 0 ? check.Reasons[0] : (MoodReason?)null;
            foreach (var (id, locale) in await HealthWatchersAsync(person.FamilyId, person.Id, ct))
            {
                var body = reason is { } r
                    ? Texts.Get(locale, "mood.unwell.body.reason", ("reason", Texts.Get(locale, $"mood.reason.{r}")), ("time", FamilyTimeZone.ToFamilyTime(now, tz).ToString("HH:mm")))
                    : Texts.Get(locale, "mood.unwell.body", ("time", FamilyTimeZone.ToFamilyTime(now, tz).ToString("HH:mm")));
                await publisher.AddAsync(id, person.FamilyId, NotificationKind.ElderUnwell, Texts.Get(locale, "mood.unwell.title", ("person", person.FirstName)),
                    body, null, person.Id, $"mood:unwell:{person.Id:N}:{day:yyyyMMdd}:{id:N}", ct);
            }
        }

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            // Two taps at once: the other request saved today's answer first; this one changes it.
            db.ChangeTracker.Clear();
            check = await db.MoodChecks.FirstAsync(m => m.ChildId == person.Id && m.Day == day, ct);
            check.Answer(mood, mood == MoodValue.Unwell ? reasons : [], now);
            await db.SaveChangesAsync(ct);
        }

        await CheckInAsync(person, null, ct);
        await publisher.FlushPushAsync(ct);
        return check;
    }

    public async Task<ElderCheckIn> CheckInAsync(Child person, Guid? byUserId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == person.FamilyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var day = FamilyTimeZone.LocalDate(now, tz);
        var existing = await db.ElderCheckIns.FirstOrDefaultAsync(c => c.ChildId == person.Id && c.Day == day, ct);
        if (existing is not null)
        {
            return existing;
        }

        var checkIn = new ElderCheckIn(person.FamilyId, person.Id, day, byUserId, now);
        db.ElderCheckIns.Add(checkIn);
        await db.SaveChangesAsync(ct);
        return checkIn;
    }

    /// <summary>Records the help call and rings every watcher's phone (alarm sound on Android, time sensitive on iPhone).</summary>
    public async Task<HelpCall> RaiseHelpAsync(Child person, double? lat, double? lng, double? accuracy, int? battery, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var recent = now.AddMinutes(-2);
        if (await db.HelpCalls.FirstOrDefaultAsync(h => h.ChildId == person.Id && h.HandledByUserId == null && h.CreatedAt > recent, ct) is { } open)
        {
            return open;
        }

        var call = new HelpCall(person.FamilyId, person.Id, lat, lng, accuracy, battery, now);
        db.HelpCalls.Add(call);
        foreach (var (id, locale) in await WatchersAsync(person.FamilyId, person.Id, null, ct))
        {
            var title = Texts.Get(locale, "help.call.title", ("person", person.FirstName));
            var body = Texts.Get(locale, lat is null ? "help.call.body.nolocation" : "help.call.body");
            await publisher.AddAsync(id, person.FamilyId, NotificationKind.HelpCall, title, body, null, call.Id, $"help:{call.Id:N}:{id:N}", ct);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return call;
    }

    /// <summary>"Ben ilgileniyorum": the other phones stop ringing and the person's phone shows who is coming.</summary>
    public async Task<HelpCall> HandleAsync(Guid familyId, Guid helpId, Guid userId, CancellationToken ct)
    {
        var call = await db.HelpCalls.FirstOrDefaultAsync(h => h.Id == helpId && h.FamilyId == familyId, ct)
                   ?? throw new NotFoundException("help.not_found", "Help call not found.");
        if (!call.Handle(userId, clock.GetUtcNow()))
        {
            return call;
        }

        var person = await db.Children.AsNoTracking().FirstAsync(c => c.Id == call.ChildId, ct);
        var name = ElderTexts.First(await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => u.DisplayName).FirstAsync(ct));
        foreach (var (id, locale) in await WatchersAsync(familyId, call.ChildId, userId, ct))
        {
            await publisher.AddAsync(id, familyId, NotificationKind.HelpHandled,
                Texts.Get(locale, "help.handled.title", ("name", name), ("person", person.FirstName)),
                Texts.Get(locale, "help.handled.body"), null, call.Id, $"help:handled:{call.Id:N}:{id:N}", ct);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        await devicePush.SendAsync(familyId, call.ChildId, lang =>
            (Texts.Get(lang, "help.coming.title", ("name", name)), Texts.Get(lang, "help.coming.body")), ct, kind: "HelpHandled");
        return call;
    }

    public async Task<HelpCallDto> ToDtoAsync(HelpCall h, CancellationToken ct)
    {
        var person = await db.Children.AsNoTracking().Where(c => c.Id == h.ChildId).Select(c => c.FirstName).FirstAsync(ct);
        var by = h.HandledByUserId is { } uid
            ? await db.Users.AsNoTracking().Where(u => u.Id == uid).Select(u => u.DisplayName).FirstOrDefaultAsync(ct)
            : null;
        return new HelpCallDto(h.Id, h.ChildId, person, h.CreatedAt, h.Latitude, h.Longitude, h.Accuracy, h.Battery, h.HandledByUserId,
            by is null ? null : ElderTexts.First(by), h.HandledAt);
    }

    /// <param name="seesHealth">Whether the caller may see a person's mood; null = same as <paramref name="sees"/>.</param>
    public async Task<List<ElderStatusDto>> StatusAsync(Guid familyId, Func<Guid, bool> sees, CancellationToken ct, Func<Guid, bool>? seesHealth = null)
    {
        var now = clock.GetUtcNow();
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var today = FamilyTimeZone.LocalDate(now, tz);
        var elders = (await db.Children.AsNoTracking().Where(c => c.FamilyId == familyId && c.Kind == CareKind.Elder).OrderBy(c => c.CreatedAt)
            .ToListAsync(ct)).Where(c => sees(c.Id)).ToList();
        var ids = elders.Select(e => e.Id).ToList();
        var checkIns = await db.ElderCheckIns.AsNoTracking().Where(c => ids.Contains(c.ChildId) && c.Day == today).ToListAsync(ct);
        var since = now - HelpCall.ActiveFor;
        var calls = await db.HelpCalls.AsNoTracking().Where(h => ids.Contains(h.ChildId) && h.CreatedAt > since)
            .OrderByDescending(h => h.CreatedAt).ToListAsync(ct);
        var phones = await db.ChildDevices.AsNoTracking().Where(d => ids.Contains(d.ChildId) && d.RevokedAt == null).Select(d => d.ChildId).ToListAsync(ct);
        var health = seesHealth ?? sees;
        var healthIds = ids.Where(health).ToList();
        var moods = await db.MoodChecks.AsNoTracking().Where(m => healthIds.Contains(m.ChildId) && m.Day == today).ToListAsync(ct);
        var result = new List<ElderStatusDto>();
        foreach (var e in elders)
        {
            var checkIn = checkIns.FirstOrDefault(c => c.ChildId == e.Id);
            var by = checkIn?.ByUserId is { } uid
                ? await db.Users.AsNoTracking().Where(u => u.Id == uid).Select(u => u.DisplayName).FirstOrDefaultAsync(ct)
                : null;
            var late = checkIn is null && e.CheckInBy is { } t && now >= FamilyTimeZone.FromFamilyTime(today.ToDateTime(t), tz) + Grace;
            var help = calls.FirstOrDefault(h => h.ChildId == e.Id);
            var mood = moods.FirstOrDefault(m => m.ChildId == e.Id);
            result.Add(new ElderStatusDto(e.Id, e.FirstName, e.CheckInBy?.ToString("HH:mm"), checkIn?.At, by is null ? null : ElderTexts.First(by), late,
                phones.Contains(e.Id), help is null ? null : await ToDtoAsync(help, ct), mood?.Mood.ToString(),
                mood?.Reasons.Select(r => r.ToString()).ToList(), mood is null ? null : mood.AnsweredAt ?? mood.CreatedAt));
        }

        return result;
    }
}

/// <summary>
/// Every minute, for relatives with a daily check-in time: at that time their Kolay mod phone asks "Bugün nasılsın?";
/// <see cref="ElderCareService.Grace"/> later, with no "İyiyim" yet, the family gets an orange notice (once a day).
/// </summary>
public class ElderCheckInJob(HallyDbContext db, NotificationPublisher publisher, ElderCareService care, ChildDevicePush devicePush, TimeProvider clock)
{
    public async Task<int> RunAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var people = await db.Children.Where(c => c.Kind == CareKind.Elder && c.CheckInBy != null && c.PausedAt == null).ToListAsync(ct);
        var added = 0;
        foreach (var person in people)
        {
            var tz = await db.Families.AsNoTracking().Where(f => f.Id == person.FamilyId).Select(f => f.TimeZoneId).FirstAsync(ct);
            var today = FamilyTimeZone.LocalDate(now, tz);
            var due = FamilyTimeZone.FromFamilyTime(today.ToDateTime(person.CheckInBy!.Value), tz);
            if (now < due || await db.ElderCheckIns.AnyAsync(c => c.ChildId == person.Id && c.Day == today, ct))
            {
                continue;
            }

            if (person.CheckInRemindedOn != today)
            {
                person.CheckInReminded(today);
                await db.SaveChangesAsync(ct);
                await devicePush.SendAsync(person.FamilyId, person.Id, lang =>
                    (Texts.Get(lang, "checkin.ask.title"), Texts.Get(lang, "checkin.ask.body")), ct, kind: "CheckInAsk");
            }

            if (now < due + ElderCareService.Grace || now - due > TimeSpan.FromHours(12))
            {
                continue;
            }

            var time = person.CheckInBy.Value.ToString("HH:mm");
            foreach (var (id, locale) in await care.WatchersAsync(person.FamilyId, person.Id, null, ct))
            {
                if (await publisher.AddAsync(id, person.FamilyId, NotificationKind.CheckInMissed,
                        Texts.Get(locale, "checkin.missed.title", ("person", person.FirstName)),
                        Texts.Get(locale, "checkin.missed.body", ("time", time)), null, person.Id,
                        $"checkin:missed:{person.Id:N}:{today:yyyyMMdd}:{id:N}", ct))
                {
                    added++;
                }
            }
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return added;
    }
}
