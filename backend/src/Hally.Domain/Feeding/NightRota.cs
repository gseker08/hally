using Hally.Domain.Common;

namespace Hally.Domain.Feeding;

public enum NightRotaMode
{
    Off,

    /// <summary>"Dönüşümlü": the people take turns, one night each, in order.</summary>
    Rotating,

    /// <summary>"Gün gün": a fixed person for each weekday.</summary>
    ByDay,
}

/// <summary>
/// "Gece sırası": who gets up for the baby on which night. One per family. A night is named by its evening's date
/// (Tuesday night is the night from Tuesday evening to Wednesday morning). The person on duty is reminded in the evening.
/// </summary>
public class NightRota : Entity
{
    public const int MaxPeople = 6;

    private NightRota() { }

    public NightRota(Guid familyId, DateTimeOffset now)
    {
        FamilyId = familyId;
        CreatedAt = now;
        UpdatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public NightRotaMode Mode { get; private set; }

    /// <summary>"Dönüşümlü": the order; the first has the night of <see cref="StartsOn"/>.</summary>
    public List<Guid> People { get; private set; } = [];

    public DateOnly StartsOn { get; private set; }

    /// <summary>"Gün gün": seven entries, Monday first; <see cref="Guid.Empty"/> is a night with nobody set.</summary>
    public List<Guid> ByDay { get; private set; } = [];

    /// <summary>Family-local time of the evening reminder.</summary>
    public TimeOnly RemindAt { get; private set; } = new(22, 0);

    public DateTimeOffset UpdatedAt { get; private set; }

    public void Set(NightRotaMode mode, IReadOnlyList<Guid> people, DateOnly startsOn, IReadOnlyList<Guid?> byDay, TimeOnly remindAt, DateTimeOffset now)
    {
        if (mode == NightRotaMode.Rotating && (people.Count < 2 || people.Count > MaxPeople || people.Distinct().Count() != people.Count))
        {
            throw new DomainException("night.people_invalid", "Pick 2 to 6 different people to take turns.");
        }

        if (mode == NightRotaMode.ByDay && (byDay.Count != 7 || byDay.All(d => d is null)))
        {
            throw new DomainException("night.days_invalid", "Pick someone for at least one night.");
        }

        Mode = mode;
        People = mode == NightRotaMode.Rotating ? [.. people] : [];
        StartsOn = startsOn;
        ByDay = mode == NightRotaMode.ByDay ? byDay.Select(d => d ?? Guid.Empty).ToList() : [];
        RemindAt = remindAt;
        UpdatedAt = now;
    }

    /// <summary>Who has the night of <paramref name="night"/> by the plan (before any swap), or null.</summary>
    public Guid? On(DateOnly night)
    {
        switch (Mode)
        {
            case NightRotaMode.Rotating when People.Count > 0:
                var n = night.DayNumber - StartsOn.DayNumber;
                return People[((n % People.Count) + People.Count) % People.Count];
            case NightRotaMode.ByDay when ByDay.Count == 7:
                var id = ByDay[((int)night.DayOfWeek + 6) % 7];
                return id == Guid.Empty ? null : id;
            default:
                return null;
        }
    }

    /// <summary>The night that is "tonight" at a family-local time: until noon it is still last night.</summary>
    public static DateOnly NightOf(DateTime local) => DateOnly.FromDateTime(local).AddDays(local.Hour < 12 ? -1 : 0);

    /// <summary>A night wake: a feed or diaper change between 22:00 and 06:00 family time.</summary>
    public static bool IsNight(DateTime local) => local.Hour >= 22 || local.Hour < 6;
}

/// <summary>"Değiş": one night handed to someone else.</summary>
public class NightRotaSwap : Entity
{
    private NightRotaSwap() { }

    public NightRotaSwap(Guid familyId, DateOnly night, Guid userId, Guid byUserId, DateTimeOffset now)
    {
        FamilyId = familyId;
        Night = night;
        UserId = userId;
        ByUserId = byUserId;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public DateOnly Night { get; private set; }
    public Guid UserId { get; private set; }
    public Guid ByUserId { get; private set; }

    public void Hand(Guid userId, Guid byUserId)
    {
        UserId = userId;
        ByUserId = byUserId;
    }
}
