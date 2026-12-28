using Hally.Api.Common;
using Hally.Api.Features.Messages;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Health;
using Hally.Domain.Notifications;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Medications;

public record DoseDto(Guid Id, Guid MedicationId, DateTimeOffset GivenAt, Guid? GivenByUserId, string? GivenByName, string? Note, bool OverrodeWarning,
    DateTimeOffset? ScheduledFor = null);

/// <summary>One planned dose of today ("Akşam 20:00"): given (with the dose), still to come, or missed.</summary>
/// <param name="Missed">No dose marked <see cref="Medication.MissedAfter"/> after its time.</param>
public record SlotDto(string Time, DateTimeOffset At, DoseDto? Dose, bool Missed);

/// <param name="NextAllowedAt">When the next dose fits the parents' rule; null when it may be given now.</param>
public record MedicationDto(
    Guid Id,
    Guid ChildId,
    string Name,
    string? Dose,
    int MinIntervalMinutes,
    int? MaxDosesPerDay,
    bool RemindNextDose,
    string? Notes,
    bool Active,
    DoseDto? LastDose,
    int DosesLast24h,
    DateTimeOffset? NextAllowedAt,
    List<string>? Times = null,
    int? Stock = null,
    int UnitsPerDose = 1,
    int? DaysLeft = null,
    List<SlotDto>? Today = null);

/// <summary>Body of a 409 when a dose comes too soon: what was given last and when the next one fits.</summary>
public record DoseWarningDto(string Code, string Kind, DoseDto LastDose, DateTimeOffset? NextAllowedAt, MedicationDto Medication);

/// <summary>Live note that a family's medications or doses changed; apps reload the list.</summary>
public record MedicationEvent(Guid FamilyId, Guid MedicationId);

public class MedicationService(
    HallyDbContext db,
    IHubContext<ChatHub, IChatClient> hub,
    IPushSender push,
    TimeProvider clock,
    ILogger<MedicationService> logger)
{
    public async Task<List<MedicationDto>> ListAsync(Guid familyId, bool includeInactive, CancellationToken ct)
    {
        var meds = await db.Medications.AsNoTracking()
            .Where(m => m.FamilyId == familyId && (includeInactive || m.Active))
            .OrderByDescending(m => m.Active).ThenBy(m => m.CreatedAt)
            .ToListAsync(ct);
        var result = new List<MedicationDto>();
        foreach (var m in meds)
        {
            result.Add(await ToDtoAsync(m, ct));
        }

        return result;
    }

    public async Task<List<MedicationDose>> RecentDosesAsync(Guid medicationId, DateTimeOffset around, CancellationToken ct)
    {
        // Wide enough for both the interval (up to 72 h) and the 24-hour limit, on both sides of a back-dated dose.
        var from = around.AddMinutes(-Medication.MaxInterval);
        var to = around.AddMinutes(Medication.MaxInterval);
        return await db.MedicationDoses.AsNoTracking()
            .Where(d => d.MedicationId == medicationId && d.GivenAt >= from && d.GivenAt <= to)
            .ToListAsync(ct);
    }

    public async Task<MedicationDto> ToDtoAsync(Medication m, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var recent = await RecentDosesAsync(m.Id, now, ct);
        var last = recent.Where(d => d.GivenAt <= now).MaxBy(d => d.GivenAt);
        var next = m.NextAllowedAt(recent, now);
        List<SlotDto> today = [];
        if (m.IsScheduled)
        {
            var tz = await db.Families.AsNoTracking().Where(f => f.Id == m.FamilyId).Select(f => f.TimeZoneId).FirstAsync(ct);
            foreach (var at in m.SlotsOn(FamilyTimeZone.LocalDate(now, tz), tz))
            {
                var dose = recent.FirstOrDefault(d => d.ScheduledFor == at);
                today.Add(new SlotDto(FamilyTimeZone.ToFamilyTime(at, tz).ToString("HH:mm"), at, dose is null ? null : await ToDtoAsync(dose, ct),
                    dose is null && now >= at + Medication.MissedAfter));
            }
        }

        return new MedicationDto(m.Id, m.ChildId, m.Name, m.Dose, m.MinIntervalMinutes, m.MaxDosesPerDay, m.RemindNextDose, m.Notes, m.Active,
            last is null ? null : await ToDtoAsync(last, ct),
            recent.Count(d => d.GivenAt > now.AddHours(-24) && d.GivenAt <= now),
            next is { } n && n > now ? n : null,
            m.Times.Select(t => t.ToString("HH:mm")).ToList(), m.Stock, m.UnitsPerDose, m.DaysLeft, today);
    }

    /// <summary>The planned time a dose given at <paramref name="at"/> covers: the closest open slot from three hours
    /// before to six hours after it (yesterday's late slot or tomorrow's early one count too), or null.</summary>
    public async Task<DateTimeOffset?> SlotForAsync(Medication m, DateTimeOffset at, CancellationToken ct)
    {
        if (!m.IsScheduled)
        {
            return null;
        }

        var slots = await NearSlotsAsync(m, at, ct);
        if (slots.Count == 0)
        {
            return null;
        }

        var from = slots.Min();
        var to = slots.Max();
        var taken = await db.MedicationDoses.AsNoTracking()
            .Where(d => d.MedicationId == m.Id && d.ScheduledFor >= from && d.ScheduledFor <= to).Select(d => d.ScheduledFor).ToListAsync(ct);
        return slots.Where(s => !taken.Contains(s)).OrderBy(s => (s - at).Duration()).Select(s => (DateTimeOffset?)s).FirstOrDefault();
    }

    /// <summary>Whether a planned time near <paramref name="at"/> (same window as <see cref="SlotForAsync"/>) exists and is
    /// already marked.</summary>
    public async Task<bool> AnySlotMarkedNearAsync(Medication m, DateTimeOffset at, CancellationToken ct)
    {
        if (!m.IsScheduled)
        {
            return false;
        }

        var slots = await NearSlotsAsync(m, at, ct);
        return slots.Count > 0 && await db.MedicationDoses.AsNoTracking().AnyAsync(d => d.MedicationId == m.Id && d.ScheduledFor != null && slots.Contains(d.ScheduledFor.Value), ct);
    }

    /// <summary>Planned times "Aldım" can mark at <paramref name="at"/>: from 3 hours before to 6 hours after each.</summary>
    private async Task<List<DateTimeOffset>> NearSlotsAsync(Medication m, DateTimeOffset at, CancellationToken ct)
    {
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == m.FamilyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var day = FamilyTimeZone.LocalDate(at, tz);
        return new[] { day.AddDays(-1), day, day.AddDays(1) }.SelectMany(d => m.SlotsOn(d, tz))
            .Where(s => at >= s.AddHours(-3) && at <= s.AddHours(6)).ToList();
    }

    public async Task<DoseDto> ToDtoAsync(MedicationDose d, CancellationToken ct)
    {
        // No user: the relative pressed "Aldım" on their own phone (Kolay mod), so the dose shows their name.
        var name = d.GivenByUserId is { } uid
            ? await db.Users.AsNoTracking().Where(u => u.Id == uid).Select(u => u.DisplayName).FirstOrDefaultAsync(ct)
            : await db.Medications.AsNoTracking().Where(m => m.Id == d.MedicationId)
                .Join(db.Children, m => m.ChildId, c => c.Id, (m, c) => new { c.FirstName, c.Kind })
                .Where(x => x.Kind == CareKind.Elder).Select(x => x.FirstName).FirstOrDefaultAsync(ct);
        return new DoseDto(d.Id, d.MedicationId, d.GivenAt, d.GivenByUserId, name, d.Note, d.OverrodeWarning, d.ScheduledFor);
    }

    /// <summary>Tells every adult's open app to reload. Best effort.</summary>
    public async Task AnnounceAsync(Guid familyId, Guid medicationId, CancellationToken ct)
    {
        try
        {
            var adults = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).Select(m => m.UserId).ToListAsync(ct);
            await hub.Clients.Groups(adults.Select(ChatHub.UserGroup).ToList()).MedicationChanged(new MedicationEvent(familyId, medicationId));
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Realtime medication event failed");
        }
    }

    /// <summary>Pushes "Ayşe gave Ela Fever syrup at 14:05" to the other adults, so a closed app still prevents a
    /// second dose. Push only (no inbox entry): the medication page is the record.</summary>
    /// <param name="giverId">Null for "Aldım" on the relative's own phone: everyone is told they took it.</param>
    public async Task PushDoseGivenAsync(Medication med, MedicationDose dose, Guid? giverId, CancellationToken ct)
    {
        try
        {
            var family = await db.Families.AsNoTracking().FirstAsync(f => f.Id == med.FamilyId, ct);
            var child = await db.Children.AsNoTracking().Where(c => c.Id == med.ChildId).Select(c => c.FirstName).FirstAsync(ct);
            var giver = giverId is null ? null : await db.Users.AsNoTracking().Where(u => u.Id == giverId).Select(u => u.DisplayName).FirstAsync(ct);
            var first = giver is null ? null : giver.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? giver;
            var others = (await FamilyAudience.MedicationUsersAsync(db, med.FamilyId, med.ChildId, clock.GetUtcNow(), ct)).Where(u => u.Id != giverId).ToList();
            var ids = others.Select(o => o.Id).ToList();
            var devices = await db.Devices.AsNoTracking().Where(d => ids.Contains(d.UserId)).ToListAsync(ct);
            var time = FamilyTimeZone.ToFamilyTime(dose.GivenAt, family.TimeZoneId).ToString("HH:mm");
            var invalid = new List<string>();
            foreach (var user in others)
            {
                var tokens = devices.Where(d => d.UserId == user.Id).Select(d => d.Token).ToList();
                if (tokens.Count == 0)
                {
                    continue;
                }

                var (title, body) = first is null
                    ? MedicationTexts.Taken(user.Locale, child, med.Name, time)
                    : MedicationTexts.Given(user.Locale, first, child, med.Name, time);
                var data = new Dictionary<string, string> { ["kind"] = "MedicationGiven", ["familyId"] = med.FamilyId.ToString(), ["medicationId"] = med.Id.ToString() };
                invalid.AddRange(await push.SendAsync(tokens, new PushMessage(title, body, data), ct));
            }

            if (invalid.Count > 0)
            {
                await db.Devices.Where(d => invalid.Contains(d.Token)).ExecuteDeleteAsync(ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Medication push failed");
        }
    }
}

public static class MedicationTexts
{
    public static (string Title, string Body) Given(string locale, string giver, string child, string medication, string time) =>
        (Texts.Get(locale, "medication.given.title", ("child", child), ("medication", medication)),
            Texts.Get(locale, "medication.given.body", ("giver", giver), ("time", time)));

    public static (string Title, string Body) Taken(string locale, string person, string medication, string time) =>
        (Texts.Get(locale, "medication.given.title", ("child", person), ("medication", medication)),
            Texts.Get(locale, "medication.taken.body", ("person", person), ("time", time)));

    public static (string Title, string Body) Due(string locale, string child, string medication, string lastTime) =>
        (Texts.Get(locale, "medication.due.title", ("child", child), ("medication", medication)),
            Texts.Get(locale, "medication.due.body", ("time", lastTime)));

    public static (string Title, string Body) Slot(string locale, string child, string medication, string time) =>
        (Texts.Get(locale, "medication.due.title", ("child", child), ("medication", medication)),
            Texts.Get(locale, "medication.slot.body", ("time", time)));

    public static (string Title, string Body) Missed(string locale, string child, string medication, string time) =>
        (Texts.Get(locale, "medication.missed.title", ("child", child), ("time", time)),
            Texts.Get(locale, "medication.missed.body", ("medication", medication)));

    public static (string Title, string Body) Refill(string locale, string child, string medication, int days) =>
        (Texts.Get(locale, "medication.refill.title", ("medication", medication), ("days", days.ToString())),
            Texts.Get(locale, "medication.refill.body", ("child", child)));
}

/// <summary>Every minute: for medications with <see cref="Medication.RemindNextDose"/>, tells the adults when the
/// next dose fits the rule. Once per dose (dedup key), and only within an hour of that time, so an old course
/// that nobody continued does not keep reminding.</summary>
public class MedicationDueJob(HallyDbContext db, NotificationPublisher publisher, MedicationService medications, TimeProvider clock)
{
    public static readonly TimeSpan Window = TimeSpan.FromHours(1);

    public async Task<int> RunAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        // A planned medicine is reminded at its own times (MedicationScheduleJob).
        var meds = await db.Medications.AsNoTracking().Where(m => m.Active && m.RemindNextDose && m.ScheduleTimes == null && db.Children.Any(c => c.Id == m.ChildId && c.PausedAt == null)).ToListAsync(ct);
        var added = 0;
        foreach (var med in meds)
        {
            var recent = await medications.RecentDosesAsync(med.Id, now, ct);
            var last = recent.Where(d => d.GivenAt <= now).MaxBy(d => d.GivenAt);
            if (last is null || med.NextAllowedAt(recent, now) is not { } due || due > now || now - due > Window)
            {
                continue;
            }

            var family = await db.Families.AsNoTracking().FirstAsync(f => f.Id == med.FamilyId, ct);
            var child = await db.Children.AsNoTracking().Where(c => c.Id == med.ChildId).Select(c => c.FirstName).FirstAsync(ct);
            var adults = await FamilyAudience.MedicationUsersAsync(db, med.FamilyId, med.ChildId, now, ct);
            var lastTime = FamilyTimeZone.ToFamilyTime(last.GivenAt, family.TimeZoneId).ToString("HH:mm");
            foreach (var adult in adults)
            {
                var (title, body) = MedicationTexts.Due(adult.Locale, child, med.Name, lastTime);
                if (await publisher.AddAsync(adult.Id, med.FamilyId, NotificationKind.MedicationDue, title, body, null, med.Id,
                        $"med:{last.Id:N}:{adult.Id:N}", ct))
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
}

/// <summary>Every minute, for medicines with a daily plan ("Saatli plan"):
/// at a planned time with no dose marked yet, "Annem: Beloc zamanı" with "Verdim" (when reminders are on);
/// <see cref="Medication.MissedAfter"/> later, still nothing: an orange "20:00 dozu işaretlenmedi" to every adult;
/// and once per box count, "Beloc 6 günlük kaldı" when the stock lasts <see cref="Medication.RefillWarnDays"/> days or less.
/// Each one once (dedup key), and only within a few hours of its time, so a stopped server does not send old news.</summary>
public class MedicationScheduleJob(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock)
{
    public static readonly TimeSpan Window = TimeSpan.FromHours(3);

    public async Task<int> RunAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var meds = await db.Medications.AsNoTracking().Where(m => m.Active && m.ScheduleTimes != null && db.Children.Any(c => c.Id == m.ChildId && c.PausedAt == null)).ToListAsync(ct);
        if (meds.Count == 0)
        {
            return 0;
        }

        // Runs every minute: work out in memory which medicines have a slot or a refill now, then load what they need
        // in a few queries instead of a handful per medicine.
        var familyIds = meds.Select(m => m.FamilyId).Distinct().ToList();
        var zones = await db.Families.AsNoTracking().Where(f => familyIds.Contains(f.Id)).ToDictionaryAsync(f => f.Id, f => f.TimeZoneId, ct);
        var from = now - Window;
        var due = new List<(Medication Med, string Tz, List<DateTimeOffset> Slots, bool Refill)>();
        foreach (var med in meds)
        {
            var tz = zones[med.FamilyId];
            var today = FamilyTimeZone.LocalDate(now, tz);
            var slots = med.SlotsOn(today.AddDays(-1), tz).Concat(med.SlotsOn(today, tz)).Where(s => s <= now && now - s < Window).ToList();
            var refill = med.DaysLeft is { } days && days <= Medication.RefillWarnDays && med.StockUpdatedAt is not null;
            if (slots.Count > 0 || refill)
            {
                due.Add((med, tz, slots, refill));
            }
        }

        if (due.Count == 0)
        {
            return 0;
        }

        var medIds = due.Select(d => d.Med.Id).ToList();
        var given = (await db.MedicationDoses.AsNoTracking().Where(d => medIds.Contains(d.MedicationId) && d.ScheduledFor >= from)
            .Select(d => new { d.MedicationId, d.ScheduledFor }).ToListAsync(ct)).ToLookup(d => d.MedicationId, d => d.ScheduledFor);
        var personIds = due.Select(d => d.Med.ChildId).Distinct().ToList();
        var names = await db.Children.AsNoTracking().Where(c => personIds.Contains(c.Id)).ToDictionaryAsync(c => c.Id, c => c.FirstName, ct);
        var dueFamilies = due.Select(d => d.Med.FamilyId).Distinct().ToList();
        var members = (await db.FamilyMembers.AsNoTracking().Where(m => dueFamilies.Contains(m.FamilyId)).ToListAsync(ct)).ToLookup(m => m.FamilyId);
        var memberIds = members.SelectMany(g => g.Select(m => m.UserId)).Distinct().ToList();
        var locales = await db.Users.AsNoTracking().Where(u => memberIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.Locale, ct);
        var wanted = new List<(Guid UserId, Guid FamilyId, NotificationKind Kind, string Title, string Body, Guid MedId, string Key)>();
        foreach (var (med, tz, slots, refill) in due)
        {
            // Same rule as FamilyAudience.MedicationUsersAsync, for every family at once.
            var adults = members[med.FamilyId].Where(m => FamilyAudience.HearsMedication(m, med.ChildId, now) && locales.ContainsKey(m.UserId))
                .Select(m => (Id: m.UserId, Locale: locales[m.UserId])).ToList();

            var person = names[med.ChildId];
            foreach (var slot in slots.Where(s => !given[med.Id].Contains(s)))
            {
                var time = FamilyTimeZone.ToFamilyTime(slot, tz).ToString("HH:mm");
                var missed = now - slot >= Medication.MissedAfter;
                if (!missed && !med.RemindNextDose)
                {
                    continue;
                }

                foreach (var adult in adults)
                {
                    var (title, body) = missed
                        ? MedicationTexts.Missed(adult.Locale, person, med.Name, time)
                        : MedicationTexts.Slot(adult.Locale, person, med.Name, time);
                    wanted.Add((adult.Id, med.FamilyId, missed ? NotificationKind.MedicationMissed : NotificationKind.MedicationDue, title, body, med.Id,
                        $"med:{(missed ? "missed" : "slot")}:{med.Id:N}:{slot.UtcDateTime:yyyyMMddHHmm}:{adult.Id:N}"));
                }
            }

            if (refill)
            {
                foreach (var adult in adults)
                {
                    var (title, body) = MedicationTexts.Refill(adult.Locale, person, med.Name, med.DaysLeft!.Value);
                    wanted.Add((adult.Id, med.FamilyId, NotificationKind.MedicationRefill, title, body, med.Id,
                        $"med:refill:{med.Id:N}:{med.StockUpdatedAt!.Value.UtcTicks}:{adult.Id:N}"));
                }
            }
        }

        // Most of these were sent on an earlier run: one query finds them.
        var keys = wanted.Select(w => w.Key).ToList();
        var sent = (await db.Notifications.AsNoTracking().Where(n => keys.Contains(n.DedupKey)).Select(n => n.DedupKey).ToListAsync(ct)).ToHashSet();
        var added = 0;
        foreach (var w in wanted.Where(w => !sent.Contains(w.Key)))
        {
            if (await publisher.AddAsync(w.UserId, w.FamilyId, w.Kind, w.Title, w.Body, null, w.MedId, w.Key, ct))
            {
                added++;
            }
        }

        if (added > 0)
        {
            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }

        return added;
    }
}
