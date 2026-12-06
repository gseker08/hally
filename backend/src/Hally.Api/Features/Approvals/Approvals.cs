using System.Text.Json;
using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Exams;
using Hally.Api.Features.Families;
using Hally.Api.Features.Habits;
using Hally.Api.Features.Messages;
using Hally.Api.Features.Notifications;
using Hally.Api.Features.Points;
using Hally.Api.Features.School;
using Hally.Api.Features.Tasks;
using Hally.Domain.Approvals;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Habits;
using Hally.Domain.Notifications;
using Hally.Domain.Planning;
using Hally.Domain.Points;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Approvals;

/// <summary>
/// A caregiver's suggestion. Exactly one of the request fields that fits <paramref name="Kind"/> is set:
/// LessonSet → <paramref name="Lesson"/>; ExamCreate/ExamUpdate → <paramref name="Exam"/>; ExamResult →
/// <paramref name="Result"/> (its cherries are ignored); HabitCreate → <paramref name="Habit"/>; TaskCreate →
/// <paramref name="Task"/>; ChoreCreate → <paramref name="Chore"/>. ExamUpdate, ExamDelete, ExamResult and HabitDelete
/// name the exam or habit in <paramref name="TargetId"/>.
/// </summary>
/// <param name="Kind">LessonSet, ExamCreate, ExamUpdate, ExamDelete, ExamResult, HabitCreate, HabitDelete, TaskCreate or ChoreCreate.</param>
public record ProposeChangeRequest(string Kind, Guid? TargetId = null, LessonRequest? Lesson = null, ExamRequest? Exam = null,
    ExamResultRequest? Result = null, HabitRequest? Habit = null, SaveTaskRequest? Task = null, ChoreRequest? Chore = null);

/// <param name="Cherries">ExamResult: cherries the parent gives with it (default none). ChoreCreate: the chore's cherries
/// (default the suggested number).</param>
public record DecideChangeRequest(int? Cherries = null);

/// <param name="Kind">See <see cref="ProposeChangeRequest"/>.</param>
/// <param name="Status">Pending, Approved, Rejected or Withdrawn.</param>
/// <param name="ChildId">The child it is about; null for a whole-family task or chore.</param>
/// <param name="Title">"Matematik", "Dişlerini fırçala".</param>
/// <param name="Payload">The suggested request as sent (camelCase), so apps can show the pending row in place.</param>
public record PendingChangeDto(Guid Id, string Kind, string Status, Guid? ChildId, string? ChildName, Guid? TargetId, string Title,
    Guid RequestedByUserId, string RequestedByName, DateTimeOffset CreatedAt, JsonElement Payload);

/// <summary>Live note that suggestions were added or decided; apps reload them (and the lists they touch).</summary>
public record ChangesEvent(Guid FamilyId);

public class ProposeChangeRequestValidator : AbstractValidator<ProposeChangeRequest>
{
    public ProposeChangeRequestValidator()
    {
        RuleFor(x => x.Kind).Must(k => Enum.TryParse<ChangeKind>(k, true, out _)).WithMessage("Unknown change kind.");
        RuleFor(x => x.Exam!).SetValidator(new ExamRequestValidator()).When(x => x.Exam is not null);
        RuleFor(x => x.Result!).SetValidator(new ExamResultRequestValidator()).When(x => x.Result is not null);
        RuleFor(x => x.Habit!).SetValidator(new HabitRequestValidator()).When(x => x.Habit is not null);
        RuleFor(x => x.Task!).SetValidator(new SaveTaskRequestValidator()).When(x => x.Task is not null);
        RuleFor(x => x.Chore!).SetValidator(new ChoreRequestValidator()).When(x => x.Chore is not null);
        RuleFor(x => x.Lesson!).SetValidator(new LessonRequestValidator()).When(x => x.Lesson is not null);
    }
}

/// <summary>
/// "Onay bekliyor": caregivers (and "Aile üyesi") suggest timetable, exam, habit, task and cherry-chore records; a parent
/// approves or rejects each one. A parent decides per caregiver whether they may suggest adds and edits
/// (<see cref="FamilyMember.CanPropose"/>) and deletes (<see cref="FamilyMember.CanProposeDelete"/>), always only for the
/// children they look after. On approval the parent's own action runs; cherries only ever come from the parent.
/// </summary>
public class ApprovalService(
    HallyDbContext db,
    ExamService exams,
    SchoolService school,
    NotificationPublisher publisher,
    IHubContext<ChatHub, IChatClient> hub,
    TimeProvider clock,
    ILogger<ApprovalService> logger)
{
    /// <summary>Open suggestions one person may have at a time, against runaway taps.</summary>
    public const int MaxPendingPerPerson = 50;

    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    private static readonly FamilyAccessInfo ParentAccess = new(FamilyRole.Adult, null, true);

    public async Task<IReadOnlyList<PendingChangeDto>> ListAsync(Guid familyId, Guid userId, FamilyAccessInfo access, CancellationToken ct)
    {
        var query = db.PendingChanges.AsNoTracking().Where(c => c.FamilyId == familyId && c.Status == ChangeStatus.Pending);
        if (!access.IsParent)
        {
            query = query.Where(c => c.RequestedByUserId == userId);
        }

        return await ToDtosAsync(await query.OrderBy(c => c.CreatedAt).ToListAsync(ct), ct);
    }

    public async Task<PendingChangeDto> ProposeAsync(Guid familyId, Guid userId, FamilyAccessInfo access, ProposeChangeRequest request, CancellationToken ct)
    {
        if (access.IsParent)
        {
            throw new DomainException("change.not_needed", "Parents change records directly.");
        }

        var member = await db.FamilyMembers.AsNoTracking().FirstAsync(m => m.FamilyId == familyId && m.UserId == userId, ct);
        var kind = Enum.Parse<ChangeKind>(request.Kind, true);
        var (childId, title, payload, isDelete) = await DescribeAsync(familyId, kind, request, access, ct);
        if (!member.CanPropose || (isDelete && !member.CanProposeDelete))
        {
            throw new ForbiddenException(isDelete ? "change.delete_not_allowed" : "change.not_allowed",
                isDelete ? "A parent has not allowed this caregiver to suggest deletes." : "A parent has not allowed this caregiver to suggest changes.");
        }

        if (await db.PendingChanges.CountAsync(c => c.FamilyId == familyId && c.RequestedByUserId == userId && c.Status == ChangeStatus.Pending, ct) >= MaxPendingPerPerson)
        {
            throw new DomainException("change.too_many", $"At most {MaxPendingPerPerson} suggestions can wait at once.");
        }

        var change = new PendingChange(familyId, userId, kind, childId, request.TargetId, title, payload, clock.GetUtcNow());
        db.PendingChanges.Add(change);
        await db.SaveChangesAsync(ct);
        await NotifyAsync(change, null, ct);
        await AnnounceAsync(familyId, ct);
        return (await ToDtosAsync([change], ct))[0];
    }

    public async Task<PendingChangeDto> DecideAsync(Guid familyId, Guid changeId, bool approve, DecideChangeRequest? request, Guid parentId, CancellationToken ct)
    {
        var change = await db.PendingChanges.FirstOrDefaultAsync(c => c.Id == changeId && c.FamilyId == familyId, ct)
                     ?? throw new NotFoundException("change.not_found", "Suggestion not found.");
        EnsurePending(change);
        if (approve && request?.Cherries is { } cherries && (cherries < 0 || cherries > Hally.Domain.School.Exam.MaxCherries))
        {
            throw new DomainException("change.cherries_invalid", "That many cherries cannot be given here.");
        }

        change.Decide(approve, parentId, clock.GetUtcNow());
        try
        {
            // Claims the suggestion first: when both parents tap at once, only one runs it.
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateConcurrencyException)
        {
            throw new Proposals.ConflictException("change.decided", "This suggestion was already decided.");
        }

        if (approve)
        {
            try
            {
                await ApplyAsync(change, request, parentId, ct);
            }
            catch (NotFoundException)
            {
                // The exam or habit was deleted meanwhile: nothing left to change, so it stays decided (as rejected).
                db.ChangeTracker.Clear();
                await db.PendingChanges.Where(c => c.Id == change.Id).ExecuteUpdateAsync(u => u.SetProperty(c => c.Status, ChangeStatus.Rejected), ct);
                await AnnounceAsync(familyId, ct);
                throw new DomainException("change.target_gone", "What this suggestion was about no longer exists.");
            }
            catch
            {
                // Not applied (for example the exam date is no longer valid): it waits again so the parent can reject it.
                db.ChangeTracker.Clear();
                await db.PendingChanges.Where(c => c.Id == change.Id).ExecuteUpdateAsync(u => u
                    .SetProperty(c => c.Status, ChangeStatus.Pending).SetProperty(c => c.DecidedByUserId, (Guid?)null).SetProperty(c => c.DecidedAt, (DateTimeOffset?)null), CancellationToken.None);
                throw;
            }
        }

        await NotifyAsync(change, parentId, ct);
        await AnnounceAsync(familyId, ct);
        return (await ToDtosAsync([change], ct))[0];
    }

    public async Task WithdrawAsync(Guid familyId, Guid changeId, Guid userId, CancellationToken ct)
    {
        var change = await db.PendingChanges.FirstOrDefaultAsync(c => c.Id == changeId && c.FamilyId == familyId && c.RequestedByUserId == userId, ct)
                     ?? throw new NotFoundException("change.not_found", "Suggestion not found.");
        EnsurePending(change);
        change.Withdraw(clock.GetUtcNow());
        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateConcurrencyException)
        {
            throw new Proposals.ConflictException("change.decided", "This suggestion was already decided.");
        }

        await AnnounceAsync(familyId, ct);
    }

    /// <summary>Checks the suggestion against the family and the caregiver's children, and says what it is.</summary>
    private async Task<(Guid? ChildId, string Title, string Payload, bool IsDelete)> DescribeAsync(Guid familyId, ChangeKind kind, ProposeChangeRequest r,
        FamilyAccessInfo access, CancellationToken ct)
    {
        switch (kind)
        {
            case ChangeKind.LessonSet:
                {
                    var lesson = r.Lesson ?? throw Missing("lesson");
                    await EnsureChildAsync(familyId, lesson.ChildId, access, ct);
                    var clears = string.IsNullOrWhiteSpace(lesson.Subject);
                    var current = await db.Lessons.AsNoTracking()
                        .Where(l => l.ChildId == lesson.ChildId && l.Weekday == lesson.Weekday && l.Period == lesson.Period).Select(l => l.Subject).FirstOrDefaultAsync(ct);
                    if (clears && current is null)
                    {
                        throw new DomainException("change.nothing", "There is no lesson there to clear.");
                    }

                    return (lesson.ChildId, clears ? current! : lesson.Subject!.Trim(), Serialize(lesson), clears);
                }

            case ChangeKind.ExamCreate:
                {
                    var exam = r.Exam ?? throw Missing("exam");
                    await EnsureChildAsync(familyId, exam.ChildId, access, ct);
                    return (exam.ChildId, exam.Subject.Trim(), Serialize(exam), false);
                }

            case ChangeKind.ExamUpdate:
                {
                    var exam = r.Exam ?? throw Missing("exam");
                    var target = await ExamAsync(familyId, r.TargetId, access, ct);
                    await EnsureChildAsync(familyId, exam.ChildId, access, ct);
                    return (target.ChildId, exam.Subject.Trim(), Serialize(exam), false);
                }

            case ChangeKind.ExamDelete:
                {
                    var target = await ExamAsync(familyId, r.TargetId, access, ct);
                    return (target.ChildId, target.Subject, "{}", true);
                }

            case ChangeKind.ExamResult:
                {
                    var result = r.Result ?? throw Missing("result");
                    var target = await ExamAsync(familyId, r.TargetId, access, ct);
                    return (target.ChildId, target.Subject, Serialize(result with { Cherries = 0 }), false);
                }

            case ChangeKind.HabitCreate:
                {
                    var habit = r.Habit ?? throw Missing("habit");
                    await EnsureChildAsync(familyId, habit.ChildId, access, ct);
                    return (habit.ChildId, habit.Title.Trim(), Serialize(habit), false);
                }

            case ChangeKind.HabitDelete:
                {
                    var target = await db.Habits.AsNoTracking().FirstOrDefaultAsync(h => h.Id == r.TargetId && h.FamilyId == familyId, ct);
                    if (target is null || !access.SeesChild(target.ChildId))
                    {
                        throw new NotFoundException("habit.not_found", "Habit not found.");
                    }

                    return (target.ChildId, target.Title, "{}", true);
                }

            case ChangeKind.TaskCreate:
                {
                    var task = r.Task ?? throw Missing("task");
                    var children = task.EffectiveChildIds;
                    foreach (var id in children)
                    {
                        await EnsureChildAsync(familyId, id, access, ct);
                    }

                    if (children.Count == 0 && access.ChildScope is not null)
                    {
                        throw new DomainException("change.child_required", "Pick which child the task is for.");
                    }

                    if (task.AssigneeUserId is { } a && !await db.FamilyMembers.AnyAsync(m => m.FamilyId == familyId && m.UserId == a, ct))
                    {
                        throw new DomainException("task.assignee_not_member", "The assignee is not a member of this family.");
                    }

                    return (children.Count > 0 ? children[0] : null, task.Title.Trim(), Serialize(task with { ChildIds = children, ChildId = null }), false);
                }

            case ChangeKind.ChoreCreate:
                {
                    var chore = r.Chore ?? throw Missing("chore");
                    if (chore.ChildId is { } c)
                    {
                        await EnsureChildAsync(familyId, c, access, ct);
                    }
                    else if (access.ChildScope is not null)
                    {
                        throw new DomainException("change.child_required", "Pick which child the chore is for.");
                    }

                    return (chore.ChildId, chore.Title.Trim(), Serialize(chore), false);
                }

            default:
                throw new DomainException("change.kind_invalid", "Unknown change kind.");
        }
    }

    /// <summary>Runs the parent action the suggestion stands for. Whoever suggested it is kept as the creator.</summary>
    private async Task ApplyAsync(PendingChange change, DecideChangeRequest? decision, Guid parentId, CancellationToken ct)
    {
        var familyId = change.FamilyId;
        var target = change.TargetId ?? Guid.Empty;
        switch (change.Kind)
        {
            case ChangeKind.LessonSet:
                await school.SetLessonAsync(familyId, Read<LessonRequest>(change), ParentAccess, ct);
                break;
            case ChangeKind.ExamCreate:
                await exams.SaveAsync(familyId, null, Read<ExamRequest>(change), change.RequestedByUserId, ct);
                break;
            case ChangeKind.ExamUpdate:
                if (!await db.Exams.AnyAsync(e => e.Id == target && e.FamilyId == familyId, ct))
                {
                    throw new NotFoundException("exam.not_found", "Exam not found.");
                }

                await exams.SaveAsync(familyId, target, Read<ExamRequest>(change), change.RequestedByUserId, ct);
                break;
            case ChangeKind.ExamDelete:
                await exams.DeleteAsync(familyId, target, parentId, ct);
                break;
            case ChangeKind.ExamResult:
                await exams.ResultAsync(familyId, target, Read<ExamResultRequest>(change) with { Cherries = decision?.Cherries ?? 0 }, parentId, ct);
                break;
            case ChangeKind.HabitCreate:
                {
                    var habit = Read<HabitRequest>(change);
                    await EnsureChildAsync(familyId, habit.ChildId, ParentAccess, ct);
                    db.Habits.Add(new Habit(familyId, habit.ChildId, habit.Title, habit.Days, clock.GetUtcNow(), change.RequestedByUserId));
                    await db.SaveChangesAsync(ct);
                    await AnnounceHabitsAsync(familyId, ct);
                    break;
                }

            case ChangeKind.HabitDelete:
                {
                    var habit = await db.Habits.FirstOrDefaultAsync(h => h.Id == target && h.FamilyId == familyId, ct)
                                ?? throw new NotFoundException("habit.not_found", "Habit not found.");
                    db.Habits.Remove(habit);
                    await db.SaveChangesAsync(ct);
                    await AnnounceHabitsAsync(familyId, ct);
                    break;
                }

            case ChangeKind.TaskCreate:
                {
                    var t = Read<SaveTaskRequest>(change);
                    var children = t.EffectiveChildIds;
                    if (!await db.AllChildrenInFamilyAsync(familyId, children, ct))
                    {
                        throw new NotFoundException("child.not_found", "Child not found.");
                    }

                    var assignee = t.AssigneeUserId is { } a && await db.FamilyMembers.AnyAsync(m => m.FamilyId == familyId && m.UserId == a, ct) ? a : (Guid?)null;
                    var task = new FamilyTask(familyId, change.RequestedByUserId, t.Title, t.Notes, t.DueAt, t.AllDay, assignee, children);
                    db.Tasks.Add(task);
                    db.AuditEntries.Add(new AuditEntry { FamilyId = familyId, ActorUserId = parentId, Action = "task.created", EntityType = "task", EntityId = task.Id, At = clock.GetUtcNow() });
                    await db.SaveChangesAsync(ct);
                    break;
                }

            case ChangeKind.ChoreCreate:
                {
                    var c = Read<ChoreRequest>(change);
                    if (c.ChildId is { } childId)
                    {
                        await EnsureChildAsync(familyId, childId, ParentAccess, ct);
                    }

                    db.Chores.Add(new Chore(familyId, c.Title, decision?.Cherries is { } n and > 0 ? n : c.Points, c.ChildId, clock.GetUtcNow(), change.RequestedByUserId));
                    await db.SaveChangesAsync(ct);
                    await AnnouncePointsAsync(familyId, ct);
                    break;
                }
        }
    }

    private async Task<Hally.Domain.School.Exam> ExamAsync(Guid familyId, Guid? examId, FamilyAccessInfo access, CancellationToken ct)
    {
        var exam = await db.Exams.AsNoTracking().FirstOrDefaultAsync(e => e.Id == examId && e.FamilyId == familyId, ct);
        return exam is not null && access.SeesChild(exam.ChildId) ? exam : throw new NotFoundException("exam.not_found", "Exam not found.");
    }

    private async Task EnsureChildAsync(Guid familyId, Guid childId, FamilyAccessInfo access, CancellationToken ct)
    {
        if (!access.SeesChild(childId) || !await db.Children.AnyAsync(c => c.FamilyId == familyId && c.Id == childId, ct))
        {
            throw new NotFoundException("child.not_found", "Child not found.");
        }
    }

    private static void EnsurePending(PendingChange change)
    {
        if (change.Status != ChangeStatus.Pending)
        {
            throw new Proposals.ConflictException("change.decided", "This suggestion was already decided.");
        }
    }

    private static DomainException Missing(string field) => new("change.payload_missing", $"The {field} to change is missing.");

    private static string Serialize<T>(T value) => JsonSerializer.Serialize(value, Json);

    private static T Read<T>(PendingChange change) => JsonSerializer.Deserialize<T>(change.Payload, Json)!;

    private async Task<List<PendingChangeDto>> ToDtosAsync(IReadOnlyList<PendingChange> changes, CancellationToken ct)
    {
        var userIds = changes.Select(c => c.RequestedByUserId).Distinct().ToList();
        var names = await db.Users.AsNoTracking().Where(u => userIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        var childIds = changes.Select(c => c.ChildId).OfType<Guid>().Distinct().ToList();
        var children = await db.Children.AsNoTracking().Where(c => childIds.Contains(c.Id)).ToDictionaryAsync(c => c.Id, c => c.FirstName, ct);
        return changes.Select(c =>
        {
            using var doc = JsonDocument.Parse(c.Payload);
            return new PendingChangeDto(c.Id, c.Kind.ToString(), c.Status.ToString(), c.ChildId, c.ChildId is { } id ? children.GetValueOrDefault(id) : null,
                c.TargetId, c.Title, c.RequestedByUserId, names.GetValueOrDefault(c.RequestedByUserId, ""), c.CreatedAt, doc.RootElement.Clone());
        }).ToList();
    }

    /// <summary>A new suggestion goes to every parent; a decision goes back to whoever suggested it.</summary>
    private async Task NotifyAsync(PendingChange change, Guid? decidedBy, CancellationToken ct)
    {
        try
        {
            var actorId = decidedBy ?? change.RequestedByUserId;
            var actor = await db.Users.AsNoTracking().Where(u => u.Id == actorId).Select(u => u.DisplayName).FirstAsync(ct);
            var child = change.ChildId is { } cid ? await db.Children.AsNoTracking().Where(c => c.Id == cid).Select(c => c.FirstName).FirstOrDefaultAsync(ct) : null;
            var recipients = decidedBy is null
                ? await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == change.FamilyId && m.Role != FamilyRole.Caregiver)
                    .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct)
                : await db.Users.AsNoTracking().Where(u => u.Id == change.RequestedByUserId).Select(u => new { u.Id, u.Locale }).ToListAsync(ct);
            var kind = decidedBy is null ? NotificationKind.ChangeProposed : NotificationKind.ChangeDecided;
            var titleKey = decidedBy is null ? "change.proposed.title" : change.Status == ChangeStatus.Approved ? "change.approved.title" : "change.rejected.title";
            var added = false;
            foreach (var r in recipients)
            {
                var lang = Locales.Normalize(r.Locale);
                var what = Texts.Get(lang, $"change.kind.{change.Kind}");
                var body = child is null ? $"{what}: {change.Title}" : $"{what}: {change.Title} · {child}";
                added |= await publisher.AddAsync(r.Id, change.FamilyId, kind, Texts.Get(lang, titleKey, ("name", actor)), body, null, change.ChildId,
                    $"change:{change.Id:N}:{change.Status}:{r.Id:N}", ct);
            }

            if (added)
            {
                await db.SaveChangesAsync(ct);
                await publisher.FlushPushAsync(ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Suggestion notification failed");
        }
    }

    private async Task<List<string>> GroupsAsync(Guid familyId, CancellationToken ct) =>
        (await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).Select(m => m.UserId).ToListAsync(ct)).Select(ChatHub.UserGroup).ToList();

    private async Task AnnounceAsync(Guid familyId, CancellationToken ct)
    {
        try
        {
            await hub.Clients.Groups(await GroupsAsync(familyId, ct)).ChangesChanged(new ChangesEvent(familyId));
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Realtime suggestions event failed");
        }
    }

    private async Task AnnounceHabitsAsync(Guid familyId, CancellationToken ct)
    {
        try
        {
            await hub.Clients.Groups(await GroupsAsync(familyId, ct)).HabitsChanged(new HabitsEvent(familyId));
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Realtime habits event failed");
        }
    }

    private async Task AnnouncePointsAsync(Guid familyId, CancellationToken ct)
    {
        try
        {
            await hub.Clients.Groups(await GroupsAsync(familyId, ct)).PointsChanged(new PointsEvent(familyId));
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Realtime points event failed");
        }
    }
}

/// <summary>Suggestions waiting for a parent. Caregivers send and see their own; parents see all and decide.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/changes")]
public class ChangesController(ApprovalService approvals) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet]
    public Task<IReadOnlyList<PendingChangeDto>> List(Guid familyId, CancellationToken ct) =>
        approvals.ListAsync(familyId, User.UserId(), HttpContext.Access(), ct);

    [CaregiverAllowed]
    [HttpPost]
    [Idempotent]
    [ProducesResponseType<PendingChangeDto>(201)]
    public async Task<IActionResult> Propose(Guid familyId, ProposeChangeRequest request, CancellationToken ct) =>
        StatusCode(201, await approvals.ProposeAsync(familyId, User.UserId(), HttpContext.Access(), request, ct));

    [HttpPost("{changeId:guid}/approve")]
    public Task<PendingChangeDto> Approve(Guid familyId, Guid changeId, [FromBody(EmptyBodyBehavior = Microsoft.AspNetCore.Mvc.ModelBinding.EmptyBodyBehavior.Allow)] DecideChangeRequest? request,
        CancellationToken ct) =>
        approvals.DecideAsync(familyId, changeId, true, request, User.UserId(), ct);

    [HttpPost("{changeId:guid}/reject")]
    public Task<PendingChangeDto> Reject(Guid familyId, Guid changeId, CancellationToken ct) =>
        approvals.DecideAsync(familyId, changeId, false, null, User.UserId(), ct);

    /// <summary>The caregiver takes back their own suggestion before a parent decides.</summary>
    [CaregiverAllowed]
    [HttpDelete("{changeId:guid}")]
    public async Task<IActionResult> Withdraw(Guid familyId, Guid changeId, CancellationToken ct)
    {
        await approvals.WithdrawAsync(familyId, changeId, User.UserId(), ct);
        return NoContent();
    }
}
