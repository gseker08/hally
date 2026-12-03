using Hally.Domain.Common;

namespace Hally.Domain.Health;

/// <summary>
/// A medicine a child is taking, with the spacing the parents entered (from the doctor or the leaflet).
/// Hally never suggests a dose or an interval: it only records doses and warns when one comes sooner than the
/// parents' own rule allows, so two parents do not give the same dose twice.
/// </summary>
public class Medication : Entity
{
    public const int MinInterval = 30;
    public const int MaxInterval = 72 * 60;
    public const int MaxTimes = 8;
    public const int MaxStock = 9999;

    /// <summary>A planned dose with no dose marked this long after its time counts as missed ("işaretlenmedi").</summary>
    public static readonly TimeSpan MissedAfter = TimeSpan.FromMinutes(30);

    /// <summary>"Kutuda X günlük kaldı" once the stock covers this many days or fewer.</summary>
    public const int RefillWarnDays = 7;

    private Medication() { }

    public Medication(Guid familyId, Guid childId, Guid createdByUserId, string name, string? dose, int minIntervalMinutes,
        int? maxDosesPerDay, bool remindNextDose, string? notes, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        CreatedByUserId = createdByUserId;
        CreatedAt = now;
        Update(name, dose, minIntervalMinutes, maxDosesPerDay, remindNextDose, notes, true);
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public Guid? CreatedByUserId { get; private set; }
    public string Name { get; private set; } = default!;

    /// <summary>Free text such as "5 ml" or "1 tablet".</summary>
    public string? Dose { get; private set; }

    /// <summary>Doses closer together than this get a warning.</summary>
    public int MinIntervalMinutes { get; private set; }

    /// <summary>Most doses in any 24 hours; null for no limit.</summary>
    public int? MaxDosesPerDay { get; private set; }

    /// <summary>Remind the adults when the next dose may be given.</summary>
    public bool RemindNextDose { get; private set; }

    public string? Notes { get; private set; }

    /// <summary>False once the course is over; kept for the history.</summary>
    public bool Active { get; private set; }

    /// <summary>"Saatli plan": the same family-local times every day, as "08:00,20:00"; null for "when needed".</summary>
    public string? ScheduleTimes { get; private set; }

    /// <summary>Units (tablets, sachets) left in the box; null when nobody counts.</summary>
    public int? Stock { get; private set; }

    /// <summary>Units one dose takes from <see cref="Stock"/>.</summary>
    public int UnitsPerDose { get; private set; } = 1;

    /// <summary>When the family last counted the box; one refill warning per count.</summary>
    public DateTimeOffset? StockUpdatedAt { get; private set; }

    public IReadOnlyList<TimeOnly> Times =>
        string.IsNullOrEmpty(ScheduleTimes) ? [] : ScheduleTimes.Split(',').Select(t => TimeOnly.ParseExact(t, "HH:mm")).ToList();

    public bool IsScheduled => !string.IsNullOrEmpty(ScheduleTimes);

    /// <summary>Sets the daily plan. Times are the family's own (from the doctor); Hally never proposes them.</summary>
    public void SetSchedule(IEnumerable<TimeOnly>? times)
    {
        var list = (times ?? []).Select(t => new TimeOnly(t.Hour, t.Minute)).Distinct().Order().ToList();
        if (list.Count > MaxTimes)
        {
            throw new DomainException("medication.times_invalid", $"At most {MaxTimes} times a day.");
        }

        ScheduleTimes = list.Count == 0 ? null : string.Join(',', list.Select(t => t.ToString("HH:mm")));
    }

    /// <summary>"Kutu sayısını güncelle": a new count of the box (null stops counting).</summary>
    public void SetStock(int? stock, int unitsPerDose, DateTimeOffset now)
    {
        if (stock is < 0 or > MaxStock || unitsPerDose is < 1 or > 20)
        {
            throw new DomainException("medication.stock_invalid", $"Stock must be 0-{MaxStock} and a dose 1-20 units.");
        }

        if (stock != Stock || StockUpdatedAt is null)
        {
            StockUpdatedAt = stock is null ? null : now;
        }

        Stock = stock;
        UnitsPerDose = unitsPerDose;
    }

    /// <summary>A dose was given: the box has one dose less. Never below zero.</summary>
    public void TakeFromStock()
    {
        if (Stock is { } s)
        {
            Stock = Math.Max(0, s - UnitsPerDose);
        }
    }

    /// <summary>A dose was undone: back in the box.</summary>
    public void ReturnToStock()
    {
        if (Stock is { } s)
        {
            Stock = Math.Min(MaxStock, s + UnitsPerDose);
        }
    }

    /// <summary>Whole days the box lasts with the daily plan; null without a plan or a count.</summary>
    public int? DaysLeft => Stock is { } s && IsScheduled ? s / (UnitsPerDose * Times.Count) : null;

    /// <summary>The planned doses of one family-local day, as instants.</summary>
    public List<DateTimeOffset> SlotsOn(DateOnly day, string timeZoneId) =>
        Times.Select(t => FamilyTimeZone.FromFamilyTime(day.ToDateTime(t), timeZoneId)).ToList();

    public void Update(string name, string? dose, int minIntervalMinutes, int? maxDosesPerDay, bool remindNextDose, string? notes, bool active)
    {
        if (string.IsNullOrWhiteSpace(name) || name.Trim().Length > 60)
        {
            throw new DomainException("medication.name_invalid", "Name must be 1-60 characters.");
        }

        if (dose is { Length: > 40 } || notes is { Length: > 300 })
        {
            throw new DomainException("medication.text_too_long", "Dose is at most 40 and notes at most 300 characters.");
        }

        if (minIntervalMinutes is < MinInterval or > MaxInterval)
        {
            throw new DomainException("medication.interval_invalid", $"Interval must be {MinInterval}-{MaxInterval} minutes.");
        }

        if (maxDosesPerDay is < 1 or > 24)
        {
            throw new DomainException("medication.max_invalid", "Max doses per day must be 1-24.");
        }

        Name = name.Trim();
        Dose = string.IsNullOrWhiteSpace(dose) ? null : dose.Trim();
        MinIntervalMinutes = minIntervalMinutes;
        MaxDosesPerDay = maxDosesPerDay;
        RemindNextDose = remindNextDose;
        Notes = string.IsNullOrWhiteSpace(notes) ? null : notes.Trim();
        Active = active;
    }

    /// <summary>Why a dose at <paramref name="at"/> would break the parents' rule, or null when it is fine.</summary>
    /// <param name="recent">Doses of this medication from the last 24 hours (or more).</param>
    public DoseWarning? Check(IReadOnlyCollection<MedicationDose> recent, DateTimeOffset at)
    {
        var interval = TimeSpan.FromMinutes(MinIntervalMinutes);
        var tooClose = recent.Where(d => (d.GivenAt - at).Duration() < interval).OrderByDescending(d => d.GivenAt).FirstOrDefault();
        if (tooClose is not null)
        {
            return new DoseWarning(DoseWarningKind.TooSoon, tooClose, NextAllowedAt(recent, at));
        }

        if (MaxDosesPerDay is { } max && recent.Count(d => d.GivenAt > at.AddHours(-24) && d.GivenAt <= at) >= max)
        {
            return new DoseWarning(DoseWarningKind.DailyLimit, recent.OrderByDescending(d => d.GivenAt).First(), NextAllowedAt(recent, at));
        }

        return null;
    }

    /// <summary>The earliest time after the latest dose that meets both the interval and the daily limit.</summary>
    public DateTimeOffset? NextAllowedAt(IReadOnlyCollection<MedicationDose> recent, DateTimeOffset now)
    {
        var past = recent.Where(d => d.GivenAt <= now).OrderByDescending(d => d.GivenAt).ToList();
        if (past.Count == 0)
        {
            return null;
        }

        var next = past[0].GivenAt.AddMinutes(MinIntervalMinutes);
        if (MaxDosesPerDay is { } max && past.Count >= max)
        {
            // The oldest of the last `max` doses must leave the 24-hour window.
            var limitEnds = past[max - 1].GivenAt.AddHours(24);
            if (limitEnds > next)
            {
                next = limitEnds;
            }
        }

        return next;
    }
}

public enum DoseWarningKind
{
    TooSoon,
    DailyLimit,
}

public record DoseWarning(DoseWarningKind Kind, MedicationDose Nearest, DateTimeOffset? NextAllowedAt);

/// <summary>One dose that was given.</summary>
public class MedicationDose : Entity
{
    private MedicationDose() { }

    public MedicationDose(Medication medication, Guid? givenByUserId, DateTimeOffset givenAt, string? note, bool overrodeWarning, DateTimeOffset now,
        DateTimeOffset? scheduledFor = null)
    {
        if (givenAt > now.AddMinutes(5))
        {
            throw new DomainException("medication.dose_in_future", "A dose cannot be recorded in the future.");
        }

        if (note is { Length: > 200 })
        {
            throw new DomainException("medication.text_too_long", "A note is at most 200 characters.");
        }

        MedicationId = medication.Id;
        FamilyId = medication.FamilyId;
        ChildId = medication.ChildId;
        GivenByUserId = givenByUserId;
        GivenAt = givenAt;
        Note = string.IsNullOrWhiteSpace(note) ? null : note.Trim();
        OverrodeWarning = overrodeWarning;
        ScheduledFor = scheduledFor?.ToUniversalTime();
        TakenBySelf = givenByUserId is null;
        CreatedAt = now;
    }

    public Guid MedicationId { get; private set; }
    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public Guid? GivenByUserId { get; private set; }
    public DateTimeOffset GivenAt { get; private set; }
    public string? Note { get; private set; }

    /// <summary>The adult saw the "too soon" warning and saved anyway.</summary>
    public bool OverrodeWarning { get; private set; }

    /// <summary>The planned time ("Akşam 20:00") this dose covers; null for a "when needed" dose.</summary>
    public DateTimeOffset? ScheduledFor { get; private set; }

    /// <summary>"Aldım" on the relative's own phone (Kolay mod).</summary>
    public bool TakenBySelf { get; private set; }
}
