using Hally.Domain.Common;
using Hally.Domain.Families;

namespace Hally.Domain.Care;

/// <summary>What a departing caregiver's handover item is.</summary>
public enum HandoverKind
{
    /// <summary>An open task assigned to the caregiver.</summary>
    Task = 1,

    /// <summary>A weekly school-run plan ("Okuldan alma · Pazartesi").</summary>
    DutyRule = 2,

    /// <summary>A school-run change for one date.</summary>
    DutyOverride = 3,
}

/// <summary>
/// "Kime devredilsin?": who takes over one of a departing caregiver's items when their access ends. A missing row, or a
/// null <see cref="ToUserId"/>, leaves the item unassigned (a school run then shows as empty, in orange). Applied once,
/// when the caregiver leaves the family, so the caregiver keeps doing their part until the last day.
/// </summary>
public class CaregiverHandover : Entity
{
    private CaregiverHandover() { }

    public CaregiverHandover(Guid familyId, Guid caregiverUserId, HandoverKind kind, Guid itemId, Guid? toUserId, DateTimeOffset now)
    {
        FamilyId = familyId;
        CaregiverUserId = caregiverUserId;
        Kind = kind;
        ItemId = itemId;
        ToUserId = toUserId;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid CaregiverUserId { get; private set; }
    public HandoverKind Kind { get; private set; }
    public Guid ItemId { get; private set; }
    public Guid? ToUserId { get; private set; }
}

/// <summary>"Eski bakıcılar": a caregiver who left, kept so parents can see who they were and invite them back with the
/// same children and health setting. Removed when they rejoin, when a parent deletes the row, or when they delete their account.</summary>
public class FormerCaregiver : Entity
{
    private FormerCaregiver() { }

    public FormerCaregiver(Guid familyId, Guid userId, string displayName, DateTimeOffset joinedAt, DateTimeOffset leftAt, IEnumerable<Guid> childIds, bool canSeeHealth)
    {
        FamilyId = familyId;
        UserId = userId;
        DisplayName = displayName;
        JoinedAt = joinedAt;
        LeftAt = leftAt;
        ChildIds = childIds.ToList();
        CanSeeHealth = canSeeHealth;
        CreatedAt = leftAt;
    }

    public Guid FamilyId { get; private set; }
    public Guid UserId { get; private set; }
    public string DisplayName { get; private set; } = "";
    public DateTimeOffset JoinedAt { get; private set; }
    public DateTimeOffset LeftAt { get; private set; }
    public List<Guid> ChildIds { get; private set; } = [];
    public bool CanSeeHealth { get; private set; }

    /// <summary>The same caregiver left again: keep the first start date, move the end.</summary>
    public void LeftAgain(string displayName, DateTimeOffset leftAt, IEnumerable<Guid> childIds, bool canSeeHealth)
    {
        DisplayName = displayName;
        LeftAt = leftAt;
        ChildIds = childIds.ToList();
        CanSeeHealth = canSeeHealth;
    }
}

/// <summary>
/// "Bilmeniz gerekenler": what a caregiver knows about a child (routines, things to watch, tips), written usually on
/// their last day. It stays on the child's page for parents and the next caregiver. One per child and author.
/// </summary>
public class CaregiverNote : Entity
{
    public const int MaxField = 500;

    private CaregiverNote() { }

    public CaregiverNote(Guid familyId, Guid childId, Guid byUserId, string byName, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        ByUserId = byUserId;
        ByName = byName;
        CreatedAt = now;
        UpdatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }

    /// <summary>Null once the author deleted their account; the note stays with the family.</summary>
    public Guid? ByUserId { get; private set; }

    /// <summary>The author's name when writing, so the note still says who wrote it after they leave.</summary>
    public string? ByName { get; private set; }

    public string? Routines { get; private set; }
    public string? Watch { get; private set; }
    public string? Tips { get; private set; }
    public DateTimeOffset UpdatedAt { get; private set; }

    public void Fill(string? routines, string? watch, string? tips, DateTimeOffset now)
    {
        Routines = Clean(routines);
        Watch = Clean(watch);
        Tips = Clean(tips);
        if (Routines is null && Watch is null && Tips is null)
        {
            throw new DomainException("note.empty", "Write at least one line.");
        }

        UpdatedAt = now;
    }

    private static string? Clean(string? text)
    {
        text = string.IsNullOrWhiteSpace(text) ? null : text.Trim();
        return text?.Length > MaxField
            ? throw new DomainException("note.too_long", $"Each part can be up to {MaxField} characters.")
            : text;
    }
}
