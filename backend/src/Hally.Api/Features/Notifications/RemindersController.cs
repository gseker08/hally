using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Domain.Common;
using Hally.Domain.Notifications;
using Hally.Domain.Planning;
using Hally.Infrastructure.Analytics;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Notifications;

public record ReminderDto(Guid Id, string Target, Guid TargetId, Guid? RecipientUserId, DateTimeOffset FireAt, string Status);

/// <param name="ForEveryone">false = only the caller is reminded; true = every adult in the family.</param>
public record CreateReminderRequest(ReminderTarget Target, Guid TargetId, DateTimeOffset FireAt, bool ForEveryone);

public class CreateReminderRequestValidator : AbstractValidator<CreateReminderRequest>
{
    public CreateReminderRequestValidator()
    {
        // Pregnancy check-up reminders are made by the check-up itself (only its viewers may know about it).
        RuleFor(x => x.Target).Must(t => t is ReminderTarget.Task or ReminderTarget.Event);
        RuleFor(x => x.TargetId).NotEmpty();
    }
}

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[CaregiverAllowed]
[Route("api/v1/families/{familyId:guid}/reminders")]
public class RemindersController(HallyDbContext db, IAnalytics analytics, Billing.EntitlementService entitlements, TimeProvider clock) : ControllerBase
{
    /// <summary>Scheduled reminders, optionally for one task or event.</summary>
    [HttpGet]
    public async Task<ActionResult<IReadOnlyList<ReminderDto>>> List(Guid familyId, [FromQuery] Guid? targetId, CancellationToken ct)
    {
        var query = db.Reminders.AsNoTracking()
            .Where(r => r.FamilyId == familyId && r.Status == ReminderStatus.Scheduled && r.Target != ReminderTarget.PregnancyCheckup);
        if (targetId is { } t)
        {
            query = query.Where(r => r.TargetId == t);
        }

        return (await query.OrderBy(r => r.FireAt).Take(200).ToListAsync(ct)).Select(ToDto).ToList();
    }

    [HttpPost]
    [Idempotent]
    [ProducesResponseType<ReminderDto>(201)]
    public async Task<IActionResult> Create(Guid familyId, CreateReminderRequest request, CancellationToken ct)
    {
        var access = HttpContext.Access();
        bool visible;
        if (request.Target == ReminderTarget.Task)
        {
            var task = await db.Tasks.Where(x => x.Id == request.TargetId && x.FamilyId == familyId && x.State == TaskState.Open)
                .Select(x => new { x.ChildIds, x.AssigneeUserId }).FirstOrDefaultAsync(ct);
            visible = task is not null && access.SeesTask(task.ChildIds, task.AssigneeUserId, User.UserId());
        }
        else
        {
            var childIds = await db.Events.Where(x => x.Id == request.TargetId && x.FamilyId == familyId).Select(x => x.ChildIds).FirstOrDefaultAsync(ct);
            visible = childIds is not null && access.SeesTagged(childIds);
        }

        // A caregiver reminds only about tasks they may see and events of their children (or the whole family).
        if (!visible)
        {
            throw new NotFoundException("reminder.target_not_found", "The task or event was not found in this family.");
        }

        var scheduled = await db.Reminders.CountAsync(r => r.TargetId == request.TargetId && r.Status == ReminderStatus.Scheduled, ct);
        if (scheduled >= Reminder.MaxPerTarget)
        {
            throw new DomainException("reminder.limit", $"At most {Reminder.MaxPerTarget} reminders per item.");
        }

        // Free: one reminder per item; more ("advanced reminders") is Family Plus.
        await entitlements.EnsureCanRemindAsync(familyId, request.TargetId, ct);

        var userId = User.UserId();
        var now = clock.GetUtcNow();
        var reminder = new Reminder(familyId, userId, request.Target, request.TargetId, request.ForEveryone ? null : userId, request.FireAt, now);
        db.Reminders.Add(reminder);
        analytics.Track(AnalyticsEvents.ReminderCreated, userId, familyId, new Dictionary<string, object?>
        {
            ["target"] = request.Target.ToString().ToLowerInvariant(),
            ["for_everyone"] = request.ForEveryone,
        });
        await db.SaveChangesAsync(ct);
        return StatusCode(201, ToDto(reminder));
    }

    [HttpDelete("{reminderId:guid}")]
    public async Task<IActionResult> Cancel(Guid familyId, Guid reminderId, CancellationToken ct)
    {
        // Parents may cancel any reminder; a caregiver only the ones they set.
        var parent = HttpContext.IsParent();
        var me = User.UserId();
        var reminder = await db.Reminders.FirstOrDefaultAsync(r => r.Id == reminderId && r.FamilyId == familyId && (parent || r.CreatedByUserId == me), ct)
                       ?? throw new NotFoundException("reminder.not_found", "Reminder not found.");
        reminder.Cancel();
        await db.SaveChangesAsync(ct);
        return NoContent();
    }

    public static ReminderDto ToDto(Reminder r) => new(r.Id, r.Target.ToString(), r.TargetId, r.RecipientUserId, r.FireAt, r.Status.ToString());
}
