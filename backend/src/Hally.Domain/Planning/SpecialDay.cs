using Hally.Domain.Common;

namespace Hally.Domain.Planning;

public enum SpecialDayKind
{
    Birthday,
    Anniversary,
    Other,
}

/// <summary>
/// Özel gün: a birthday, an anniversary or another yearly day ("Anneannenin doğum günü", "Evlilik yıl dönümü").
/// It repeats every year on <see cref="Month"/>/<see cref="Day"/>; 29 February falls on 28 February in other years.
/// <see cref="Year"/> is optional and gives the age or the anniversary number. A day can be about one of the
/// children (<see cref="ChildId"/>; the child's name is shown) or about anyone else (<see cref="Title"/>).
/// <see cref="ParentsOnly"/> keeps a surprise from the children, caregivers and relatives.
/// </summary>
public class SpecialDay : Entity
{
    public const int MaxTitle = 60;
    public const int MaxPerFamily = 200;

    /// <summary>Reminders go out from this family-local hour.</summary>
    public const int ReminderHour = 9;

    private SpecialDay() { }

    public SpecialDay(Guid familyId, Guid createdByUserId, DateTimeOffset now)
    {
        FamilyId = familyId;
        CreatedByUserId = createdByUserId;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid? CreatedByUserId { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }
    public SpecialDayKind Kind { get; private set; }

    /// <summary>Who or what the day is for. Null when <see cref="ChildId"/> names the person.</summary>
    public string? Title { get; private set; }

    public Guid? ChildId { get; private set; }
    public int Month { get; private set; }
    public int Day { get; private set; }

    /// <summary>Birth or wedding year; optional.</summary>
    public int? Year { get; private set; }

    public bool ParentsOnly { get; private set; }
    public bool RemindWeekBefore { get; private set; }
    public bool RemindDayBefore { get; private set; }
    public bool RemindOnDay { get; private set; }

    public void Update(SpecialDayKind kind, string? title, Guid? childId, int month, int day, int? year, bool parentsOnly,
        bool remindWeekBefore, bool remindDayBefore, bool remindOnDay, DateOnly today)
    {
        if (!Enum.IsDefined(kind))
        {
            throw new DomainException("special_day.kind_invalid", "Unknown kind of day.");
        }

        title = string.IsNullOrWhiteSpace(title) ? null : title.Trim();
        if (title is { Length: > MaxTitle } || (title is null && childId is null))
        {
            throw new DomainException("special_day.title_invalid", $"Give a name of 1-{MaxTitle} characters or pick a child.");
        }

        if (month is < 1 or > 12 || day < 1 || day > DateTime.DaysInMonth(2024, month))
        {
            throw new DomainException("special_day.date_invalid", "That day does not exist.");
        }

        if (year is { } y && (y < 1900 || y > today.Year || (y == today.Year && new DateOnly(y, month, Math.Min(day, DateTime.DaysInMonth(y, month))) > today)))
        {
            throw new DomainException("special_day.year_invalid", "The year must be in the past.");
        }

        Kind = kind;
        Title = title;
        ChildId = childId;
        Month = month;
        Day = day;
        Year = year;
        ParentsOnly = parentsOnly;
        RemindWeekBefore = remindWeekBefore;
        RemindDayBefore = remindDayBefore;
        RemindOnDay = remindOnDay;
    }

    /// <summary>This year's date, or next year's once it has passed. Today counts as upcoming.</summary>
    public DateOnly NextDate(DateOnly today)
    {
        var thisYear = On(today.Year);
        return thisYear >= today ? thisYear : On(today.Year + 1);
    }

    /// <summary>The age or anniversary number reached on <paramref name="date"/>; null without a year.</summary>
    public int? Turning(DateOnly date) => Year is { } y ? date.Year - y : null;

    /// <summary>Whether a reminder is due <paramref name="daysLeft"/> days before.</summary>
    public bool RemindsAt(int daysLeft) => daysLeft switch
    {
        7 => RemindWeekBefore,
        1 => RemindDayBefore,
        0 => RemindOnDay,
        _ => false,
    };

    private DateOnly On(int year) => new(year, Month, Math.Min(Day, DateTime.DaysInMonth(year, Month)));
}
