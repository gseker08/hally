using Hally.Domain.Common;

namespace Hally.Domain.Families;

public enum VisitKind
{
    Call,
    Visit,
}

/// <summary>"Ziyaret sırası": who calls or visits a relative on which weekday. Siblings share the care fairly and
/// everyone sees whose turn it is.</summary>
public class CareVisitPlan : Entity
{
    public const int MaxRows = 21;

    private CareVisitPlan() { }

    public CareVisitPlan(Guid familyId, Guid childId, DayOfWeek day, Guid userId, VisitKind kind, string? note, DateTimeOffset now)
    {
        note = string.IsNullOrWhiteSpace(note) ? null : note.Trim();
        if (note is { Length: > 80 })
        {
            throw new DomainException("visit.note_too_long", "A note is at most 80 characters.");
        }

        FamilyId = familyId;
        ChildId = childId;
        Day = day;
        UserId = userId;
        Kind = kind;
        Note = note;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public DayOfWeek Day { get; private set; }
    public Guid UserId { get; private set; }
    public VisitKind Kind { get; private set; }
    public string? Note { get; private set; }
}

/// <summary>"Aradım" / "Ziyaret ettim": one call or visit that happened.</summary>
public class CareVisitLog : Entity
{
    /// <summary>Calls and visits are kept for a year (the "last visit" needs some history), then deleted nightly.</summary>
    public const int RetentionDays = 365;

    private CareVisitLog() { }

    public CareVisitLog(Guid familyId, Guid childId, Guid userId, VisitKind kind, string? note, DateTimeOffset at)
    {
        note = string.IsNullOrWhiteSpace(note) ? null : note.Trim();
        if (note is { Length: > 200 })
        {
            throw new DomainException("visit.note_too_long", "A note is at most 200 characters.");
        }

        FamilyId = familyId;
        ChildId = childId;
        UserId = userId;
        Kind = kind;
        Note = note;
        At = at;
        CreatedAt = at;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public Guid UserId { get; private set; }
    public VisitKind Kind { get; private set; }
    public string? Note { get; private set; }
    public DateTimeOffset At { get; private set; }
}
