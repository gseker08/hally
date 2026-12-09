using Hally.Domain.Common;

namespace Hally.Domain.Location;

/// <summary>Who a <see cref="LocationShare"/> belongs to: a family member (adult or caregiver) or a child phone.</summary>
public enum LocationSubject
{
    Member,
    Child,
}

/// <summary>"1 saat", "Bugün" or "Hep" on the "Konumum" page.</summary>
public enum ShareDuration
{
    Hour,
    Today,
    Always,
}

public enum PlaceTransition
{
    Arrived,
    Left,
}

/// <summary>
/// One person's location sharing in a family, holding only the LAST known position (no route history, by design: KVKK
/// data minimisation). Adults turn their own sharing on and off; a child's sharing is set by a parent and shown on the
/// child's phone at all times. Turning sharing off, or a temporary share running out, forgets the position.
/// </summary>
public class LocationShare : Entity
{
    /// <summary>Positions less accurate than this still move the pin but never trigger arrive/leave alerts.</summary>
    public const double MaxAlertAccuracyMeters = 250;

    private LocationShare() { }

    public LocationShare(Guid familyId, LocationSubject kind, Guid subjectId, DateTimeOffset now)
    {
        FamilyId = familyId;
        Kind = kind;
        SubjectId = subjectId;
        CreatedAt = now;
        UpdatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public LocationSubject Kind { get; private set; }

    /// <summary>The member's user id, or the child id.</summary>
    public Guid SubjectId { get; private set; }

    public bool Enabled { get; private set; }

    /// <summary>When a temporary share ends (null = until turned off).</summary>
    public DateTimeOffset? Until { get; private set; }

    /// <summary>Caregivers and family members (caregiver-role members, by user id) who may see this person. Parents always
    /// see everyone; a caregiver still only sees the children they look after.</summary>
    public List<Guid> VisibleTo { get; private set; } = [];

    public bool SeenBy(Guid caregiverUserId) => VisibleTo.Contains(caregiverUserId);

    public double? Latitude { get; private set; }
    public double? Longitude { get; private set; }
    public double? AccuracyMeters { get; private set; }
    public int? BatteryPercent { get; private set; }
    public DateTimeOffset? PositionAt { get; private set; }

    /// <summary>The saved place the person is in now, and since when.</summary>
    public Guid? PlaceId { get; private set; }
    public DateTimeOffset? PlaceSince { get; private set; }

    public DateTimeOffset UpdatedAt { get; private set; }

    /// <summary>A relative ("Yakınım") with a Kolay mod phone: sharing starts only after they say yes on their own phone.</summary>
    public bool NeedsConsent { get; private set; }

    /// <summary>The relative's answer on their phone: null while not answered, false once they said no or turned it off.</summary>
    public bool? Consent { get; private set; }

    public DateTimeOffset? ConsentAt { get; private set; }

    public bool IsActive(DateTimeOffset now) => Enabled && (Until is not { } until || until > now) && (!NeedsConsent || Consent == true);

    /// <summary>The family asked to see a relative on the map: their phone asks again, whatever they said before.</summary>
    public void AskConsent()
    {
        NeedsConsent = true;
        Consent = null;
        ConsentAt = null;
        Forget();
    }

    /// <summary>The relative's own answer on their Kolay mod phone. Yes also works when nobody asked: they start sharing
    /// themselves (with the parents). No answers the family's question; once they shared, no stops it altogether.
    /// Both forget the position when sharing ends.</summary>
    public void Answer(bool yes, DateTimeOffset now)
    {
        if (yes)
        {
            if (!Enabled)
            {
                Enabled = true;
                Until = null;
            }

            NeedsConsent = true;
        }
        else if (!Enabled || !NeedsConsent)
        {
            throw new DomainException("location.not_asked", "Nobody asked to share this location.");
        }
        else if (Consent == true)
        {
            Enabled = false; // stopped by the relative: the family has to ask again
        }

        Consent = yes;
        ConsentAt = now;
        UpdatedAt = now;
        if (!yes)
        {
            Forget();
        }
    }

    public bool HasPosition => Latitude is not null && Longitude is not null;

    /// <summary>Turns sharing on (for <paramref name="until"/>) or off. Off forgets the position.</summary>
    public void Set(bool enabled, DateTimeOffset? until, IEnumerable<Guid> visibleTo, DateTimeOffset now)
    {
        Enabled = enabled;
        Until = enabled ? until : null;
        VisibleTo = visibleTo.Distinct().ToList();
        UpdatedAt = now;
        if (!enabled)
        {
            Forget();
        }
    }

    /// <summary>A temporary share ran out: sharing goes off and the position is forgotten.</summary>
    public void Expire(DateTimeOffset now)
    {
        Enabled = false;
        Until = null;
        UpdatedAt = now;
        Forget();
    }

    public void Forget()
    {
        Latitude = null;
        Longitude = null;
        AccuracyMeters = null;
        BatteryPercent = null;
        PositionAt = null;
        PlaceId = null;
        PlaceSince = null;
    }

    /// <summary>Stores the new position. Returns the place changes it caused (leaving one place, arriving at another).</summary>
    public IReadOnlyList<(PlaceTransition Kind, Place Place)> Report(double latitude, double longitude, double? accuracy, int? battery,
        DateTimeOffset at, IReadOnlyList<Place> places)
    {
        if (!Geo.IsValid(latitude, longitude))
        {
            throw new DomainException("location.invalid", "Invalid coordinates.");
        }

        if (PositionAt is { } last && at < last)
        {
            return []; // an older fix arrived late
        }

        Latitude = latitude;
        Longitude = longitude;
        AccuracyMeters = accuracy is { } a && a >= 0 ? Math.Round(a, 1) : null;
        BatteryPercent = battery is { } b ? Math.Clamp(b, 0, 100) : BatteryPercent;
        PositionAt = at;
        UpdatedAt = at;

        if (AccuracyMeters is > MaxAlertAccuracyMeters)
        {
            return [];
        }

        var changes = new List<(PlaceTransition, Place)>();
        var current = PlaceId is { } id ? places.FirstOrDefault(p => p.Id == id) : null;
        if (current is not null && current.Keeps(latitude, longitude))
        {
            return changes;
        }

        if (current is not null)
        {
            changes.Add((PlaceTransition.Left, current));
        }

        // A place deleted while they were in it is simply forgotten.
        PlaceId = null;
        PlaceSince = null;
        var entered = places.Where(p => p.Contains(latitude, longitude))
            .OrderBy(p => Geo.DistanceMeters(latitude, longitude, p.Latitude, p.Longitude)).FirstOrDefault();
        if (entered is not null)
        {
            PlaceId = entered.Id;
            PlaceSince = at;
            changes.Add((PlaceTransition.Arrived, entered));
        }

        return changes;
    }
}

/// <summary>A saved place ("Ev", "Okul") drawn as a circle. Parents choose whose arrivals and departures they hear about.</summary>
public class Place : Entity
{
    public const int MaxPerFamily = 20;
    public const int MinRadius = 50;
    public const int MaxRadius = 1000;

    /// <summary>Leaving needs this much distance beyond the circle, so a pin wobbling on the edge doesn't flap.</summary>
    public const double LeaveMarginMeters = 50;

    private Place() { }

    public Place(Guid familyId, Guid createdByUserId, DateTimeOffset now)
    {
        FamilyId = familyId;
        CreatedByUserId = createdByUserId;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid? CreatedByUserId { get; private set; }
    public string Name { get; private set; } = default!;
    public string Emoji { get; private set; } = "📍";
    public double Latitude { get; private set; }
    public double Longitude { get; private set; }
    public int RadiusMeters { get; private set; } = 200;

    /// <summary>Members (user ids) and children whose arrivals/departures send an alert. Empty = nobody.</summary>
    public List<Guid> WatchIds { get; private set; } = [];

    public bool NotifyArrive { get; private set; } = true;
    public bool NotifyLeave { get; private set; } = true;

    public void Update(string name, string? emoji, double latitude, double longitude, int radius, IEnumerable<Guid> watchIds, bool arrive, bool leave)
    {
        name = name.Trim();
        if (name.Length is 0 or > 40)
        {
            throw new DomainException("place.name_invalid", "A place needs a name of up to 40 characters.");
        }

        if (!Geo.IsValid(latitude, longitude))
        {
            throw new DomainException("location.invalid", "Invalid coordinates.");
        }

        if (radius is < MinRadius or > MaxRadius)
        {
            throw new DomainException("place.radius_invalid", $"Radius must be {MinRadius}–{MaxRadius} m.");
        }

        Name = name;
        Emoji = string.IsNullOrWhiteSpace(emoji) ? "📍" : emoji.Trim().Length > 8 ? "📍" : emoji.Trim();
        Latitude = latitude;
        Longitude = longitude;
        RadiusMeters = radius;
        WatchIds = watchIds.Distinct().ToList();
        NotifyArrive = arrive;
        NotifyLeave = leave;
    }

    public bool Contains(double lat, double lng) => Geo.DistanceMeters(lat, lng, Latitude, Longitude) <= RadiusMeters;

    /// <summary>Still inside, counting the leave margin.</summary>
    public bool Keeps(double lat, double lng) => Geo.DistanceMeters(lat, lng, Latitude, Longitude) <= RadiusMeters + LeaveMarginMeters;

    public bool Alerts(Guid subjectId, PlaceTransition kind) =>
        WatchIds.Contains(subjectId) && (kind == PlaceTransition.Arrived ? NotifyArrive : NotifyLeave);
}

/// <summary>"Deniz okula vardı, 08:12". Kept for <see cref="RetentionDays"/> days, then deleted.</summary>
public class PlaceVisit : Entity
{
    public const int RetentionDays = 30;

    private PlaceVisit() { }

    public PlaceVisit(Guid familyId, Guid placeId, LocationSubject kind, Guid subjectId, PlaceTransition transition, DateTimeOffset at)
    {
        FamilyId = familyId;
        PlaceId = placeId;
        Kind = kind;
        SubjectId = subjectId;
        Transition = transition;
        At = at;
        CreatedAt = at;
    }

    public Guid FamilyId { get; private set; }
    public Guid PlaceId { get; private set; }
    public LocationSubject Kind { get; private set; }
    public Guid SubjectId { get; private set; }
    public PlaceTransition Transition { get; private set; }
    public DateTimeOffset At { get; private set; }
}

public static class Geo
{
    private const double EarthRadiusMeters = 6_371_000;

    public static bool IsValid(double lat, double lng) =>
        double.IsFinite(lat) && double.IsFinite(lng) && lat is >= -90 and <= 90 && lng is >= -180 and <= 180;

    /// <summary>Great-circle distance (haversine).</summary>
    public static double DistanceMeters(double lat1, double lng1, double lat2, double lng2)
    {
        static double Rad(double d) => d * Math.PI / 180;
        var dLat = Rad(lat2 - lat1);
        var dLng = Rad(lng2 - lng1);
        var a = Math.Sin(dLat / 2) * Math.Sin(dLat / 2) + Math.Cos(Rad(lat1)) * Math.Cos(Rad(lat2)) * Math.Sin(dLng / 2) * Math.Sin(dLng / 2);
        return 2 * EarthRadiusMeters * Math.Asin(Math.Min(1, Math.Sqrt(a)));
    }
}
