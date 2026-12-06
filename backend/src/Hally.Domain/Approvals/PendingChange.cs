using Hally.Domain.Common;

namespace Hally.Domain.Approvals;

/// <summary>What a caregiver asks to change. Each kind maps to one parent action that runs when a parent approves.</summary>
public enum ChangeKind
{
    /// <summary>Sets one timetable cell (weekday + period); an empty subject clears it, which counts as a delete.</summary>
    LessonSet,
    ExamCreate,
    ExamUpdate,
    ExamDelete,

    /// <summary>How the exam went. Cherries are never part of the request: the approving parent gives them.</summary>
    ExamResult,
    HabitCreate,
    HabitDelete,
    TaskCreate,
    ChoreCreate,
}

public enum ChangeStatus
{
    Pending,
    Approved,
    Rejected,

    /// <summary>The caregiver took it back before a parent decided.</summary>
    Withdrawn,
}

/// <summary>
/// "Onay bekliyor": a record a caregiver (or "Aile üyesi") added, changed or deleted, waiting for a parent. Nothing
/// changes in the family until a parent approves; then the parent's own action runs with <see cref="Payload"/>
/// (user's decision, 2026-12-06: everything a caregiver enters goes through a parent).
/// </summary>
public class PendingChange : Entity
{
    public const int MaxTitle = 200;

    private PendingChange() { }

    public PendingChange(Guid familyId, Guid requestedByUserId, ChangeKind kind, Guid? childId, Guid? targetId, string title, string payload, DateTimeOffset now)
    {
        FamilyId = familyId;
        RequestedByUserId = requestedByUserId;
        Kind = kind;
        ChildId = childId;
        TargetId = targetId;
        Title = title.Length > MaxTitle ? title[..MaxTitle] : title;
        Payload = payload;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid RequestedByUserId { get; private set; }
    public ChangeKind Kind { get; private set; }

    /// <summary>The child the change is about (the first one for a task tagged with several), null for a whole-family task.</summary>
    public Guid? ChildId { get; private set; }

    /// <summary>The exam or habit an update, delete or result is for.</summary>
    public Guid? TargetId { get; private set; }

    /// <summary>Short text for lists and notifications: "Matematik", "Dişlerini fırçala".</summary>
    public string Title { get; private set; } = default!;

    /// <summary>The request the caregiver sent, as JSON, replayed on approval.</summary>
    public string Payload { get; private set; } = default!;

    public ChangeStatus Status { get; private set; } = ChangeStatus.Pending;
    public Guid? DecidedByUserId { get; private set; }
    public DateTimeOffset? DecidedAt { get; private set; }

    public bool IsDelete => Kind is ChangeKind.ExamDelete or ChangeKind.HabitDelete;

    public void Decide(bool approve, Guid userId, DateTimeOffset now)
    {
        EnsurePending();
        Status = approve ? ChangeStatus.Approved : ChangeStatus.Rejected;
        DecidedByUserId = userId;
        DecidedAt = now;
    }

    public void Withdraw(DateTimeOffset now)
    {
        EnsurePending();
        Status = ChangeStatus.Withdrawn;
        DecidedAt = now;
    }

    private void EnsurePending()
    {
        if (Status != ChangeStatus.Pending)
        {
            throw new DomainException("change.decided", "This change was already decided.");
        }
    }
}
