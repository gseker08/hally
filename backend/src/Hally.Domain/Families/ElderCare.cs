using Hally.Domain.Common;

namespace Hally.Domain.Families;

/// <summary>"İyiyim": a relative said they are fine today, on their own phone (Kolay mod) or a family member wrote
/// "Konuştum, iyi" after a call. One per person and family-local day.</summary>
public class ElderCheckIn : Entity
{
    /// <summary>"İyiyim" days are kept this long, then deleted nightly.</summary>
    public const int RetentionDays = 90;

    private ElderCheckIn() { }

    public ElderCheckIn(Guid familyId, Guid childId, DateOnly day, Guid? byUserId, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        Day = day;
        ByUserId = byUserId;
        At = now;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public DateOnly Day { get; private set; }

    /// <summary>Null when the relative pressed "İyiyim" themselves.</summary>
    public Guid? ByUserId { get; private set; }
    public DateTimeOffset At { get; private set; }
}

/// <summary>"Yardım": the relative held the help button on their phone. Every adult's phone rings until someone says
/// "Ben ilgileniyorum". Hally is not an emergency service; the screen always offers 112 too.</summary>
public class HelpCall : Entity
{
    /// <summary>A call nobody answered stops showing as active after this.</summary>
    public static readonly TimeSpan ActiveFor = TimeSpan.FromHours(2);

    /// <summary>A help call (with its location) is deleted nightly after this many days.</summary>
    public const int RetentionDays = 30;

    private HelpCall() { }

    public HelpCall(Guid familyId, Guid childId, double? latitude, double? longitude, double? accuracy, int? battery, DateTimeOffset now)
    {
        if (latitude is < -90 or > 90 || longitude is < -180 or > 180 || accuracy is < 0 || battery is < 0 or > 100)
        {
            throw new DomainException("help.location_invalid", "Location or battery is out of range.");
        }

        FamilyId = familyId;
        ChildId = childId;
        Latitude = latitude;
        Longitude = longitude;
        Accuracy = accuracy;
        Battery = battery;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public double? Latitude { get; private set; }
    public double? Longitude { get; private set; }
    public double? Accuracy { get; private set; }
    public int? Battery { get; private set; }
    public Guid? HandledByUserId { get; private set; }
    public DateTimeOffset? HandledAt { get; private set; }

    public bool IsActive(DateTimeOffset now) => now - CreatedAt < ActiveFor;

    /// <summary>"Ben ilgileniyorum". The first one wins; returns false when someone already took it.</summary>
    public bool Handle(Guid userId, DateTimeOffset now)
    {
        if (HandledByUserId is not null)
        {
            return false;
        }

        HandledByUserId = userId;
        HandledAt = now;
        return true;
    }
}
