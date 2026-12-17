using Hally.Domain.Common;

namespace Hally.Domain.Feeding;

public enum DiaperKind
{
    Wet,
    Dirty,
    Both,
}

/// <summary>"Bez": one diaper change. No judgement and no targets: the app only counts and shows the last one.</summary>
public class DiaperEntry : Entity
{
    private DiaperEntry() { }

    public DiaperEntry(Guid familyId, Guid childId, Guid userId, DiaperKind kind, DateTimeOffset at, string? note, DateTimeOffset now)
    {
        if (at > now.AddMinutes(5))
        {
            throw new DomainException("diaper.in_future", "A diaper change cannot be in the future.");
        }

        if (at < now.AddDays(-14))
        {
            throw new DomainException("diaper.too_old", "Diaper changes can be added for the last 14 days.");
        }

        note = string.IsNullOrWhiteSpace(note) ? null : note.Trim();
        if (note is { Length: > 200 })
        {
            throw new DomainException("diaper.note_too_long", "A note is at most 200 characters.");
        }

        FamilyId = familyId;
        ChildId = childId;
        ByUserId = userId;
        Kind = kind;
        At = at;
        Note = note;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public Guid? ByUserId { get; private set; }
    public DiaperKind Kind { get; private set; }
    public DateTimeOffset At { get; private set; }
    public string? Note { get; private set; }
}
