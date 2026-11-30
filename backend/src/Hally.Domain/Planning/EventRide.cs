using Hally.Domain.Common;

namespace Hally.Domain.Planning;

/// <summary>Götüren (takes the child there) or getiren (brings the child back).</summary>
public enum RideLeg
{
    DropOff,
    PickUp,
}

/// <summary>
/// "Kim götürecek?": who takes a child to one occurrence of an event, or brings them back. A repeating event has one
/// row per occurrence day (family-local), so the weekly swim lesson can be a different adult each week.
/// </summary>
public class EventRide : Entity
{
    private EventRide() { }

    public EventRide(Guid familyId, Guid eventId, DateOnly day, RideLeg leg, Guid userId, Guid assignedByUserId, DateTimeOffset now)
    {
        if (!Enum.IsDefined(leg))
        {
            throw new DomainException("ride.leg_invalid", "Unknown ride leg.");
        }

        FamilyId = familyId;
        EventId = eventId;
        Day = day;
        Leg = leg;
        Assign(userId, assignedByUserId, now);
    }

    public Guid FamilyId { get; private set; }
    public Guid EventId { get; private set; }

    /// <summary>The family-local day of the occurrence.</summary>
    public DateOnly Day { get; private set; }

    public RideLeg Leg { get; private set; }
    public Guid UserId { get; private set; }
    public Guid? AssignedByUserId { get; private set; }
    public DateTimeOffset AssignedAt { get; private set; }

    public void Assign(Guid userId, Guid assignedByUserId, DateTimeOffset now)
    {
        UserId = userId;
        AssignedByUserId = assignedByUserId;
        AssignedAt = now;
    }
}
