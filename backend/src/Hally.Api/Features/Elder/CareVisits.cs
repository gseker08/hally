using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Elder;

/// <param name="DoneAt">This week's call or visit by that person on or after that weekday, or null.</param>
public record VisitPlanDto(Guid Id, string Day, Guid UserId, string UserName, string Kind, string? Note, DateTimeOffset? DoneAt);

public record VisitLogDto(Guid Id, Guid UserId, string UserName, string Kind, string? Note, DateTimeOffset At);

/// <param name="Plan">Monday first.</param>
/// <param name="Recent">The last 30 days, newest first.</param>
public record VisitsDto(Guid PersonId, IReadOnlyList<VisitPlanDto> Plan, DateTimeOffset? LastVisitAt, DateTimeOffset? LastCallAt, IReadOnlyList<VisitLogDto> Recent);

public record VisitPlanItem(DayOfWeek Day, Guid UserId, VisitKind Kind, string? Note = null);

public record SaveVisitPlanRequest(List<VisitPlanItem> Items);

public record VisitDoneRequest(VisitKind Kind, string? Note = null);

public class SaveVisitPlanRequestValidator : AbstractValidator<SaveVisitPlanRequest>
{
    public SaveVisitPlanRequestValidator()
    {
        RuleFor(x => x.Items).NotNull().Must(i => i.Count <= CareVisitPlan.MaxRows);
        RuleForEach(x => x.Items).ChildRules(i =>
        {
            i.RuleFor(x => x.Day).IsInEnum();
            i.RuleFor(x => x.Kind).IsInEnum();
            i.RuleFor(x => x.Note).MaximumLength(80);
        });
    }
}

public class VisitDoneRequestValidator : AbstractValidator<VisitDoneRequest>
{
    public VisitDoneRequestValidator()
    {
        RuleFor(x => x.Kind).IsInEnum();
        RuleFor(x => x.Note).MaximumLength(200);
    }
}

/// <summary>
/// "Ziyaret sırası": the weekly rota of who calls or visits a relative, and the calls and visits that happened. A turn
/// reminds its person in the morning; when nobody visited for <see cref="CareVisitService.OverdueAfter"/>, the
/// family hears about it once.
/// </summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/children/{childId:guid}/visits")]
public class CareVisitsController(HallyDbContext db, CareVisitService visits, TimeProvider clock) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet]
    public async Task<VisitsDto> Get(Guid familyId, Guid childId, CancellationToken ct)
    {
        await PersonAsync(familyId, childId, ct);
        return await visits.GetAsync(familyId, childId, ct);
    }

    /// <summary>Replaces the rota. Everyone on it must be an adult of the family.</summary>
    [HttpPut("plan")]
    public async Task<VisitsDto> SavePlan(Guid familyId, Guid childId, SaveVisitPlanRequest request, CancellationToken ct)
    {
        await PersonAsync(familyId, childId, ct);
        var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).Select(m => m.UserId).ToListAsync(ct);
        if (request.Items.Any(i => !members.Contains(i.UserId)))
        {
            throw new DomainException("visit.not_member", "Everyone on the rota must be in the family.");
        }

        var now = clock.GetUtcNow();
        await db.CareVisitPlans.Where(p => p.ChildId == childId && p.FamilyId == familyId).ExecuteDeleteAsync(ct);
        db.CareVisitPlans.AddRange(request.Items.Select(i => new CareVisitPlan(familyId, childId, i.Day, i.UserId, i.Kind, i.Note, now)));
        await db.SaveChangesAsync(ct);
        return await visits.GetAsync(familyId, childId, ct);
    }

    /// <summary>"Aradım" / "Ziyaret ettim".</summary>
    [CaregiverAllowed]
    [HttpPost("done")]
    public async Task<VisitsDto> Done(Guid familyId, Guid childId, VisitDoneRequest request, CancellationToken ct)
    {
        await PersonAsync(familyId, childId, ct);
        db.CareVisitLogs.Add(new CareVisitLog(familyId, childId, User.UserId(), request.Kind, request.Note, clock.GetUtcNow()));
        await db.SaveChangesAsync(ct);
        return await visits.GetAsync(familyId, childId, ct);
    }

    [CaregiverAllowed]
    [HttpDelete("log/{logId:guid}")]
    public async Task<VisitsDto> DeleteLog(Guid familyId, Guid childId, Guid logId, CancellationToken ct)
    {
        await PersonAsync(familyId, childId, ct);
        var userId = User.UserId();
        var deleted = await db.CareVisitLogs
            .Where(l => l.Id == logId && l.ChildId == childId && l.FamilyId == familyId && (l.UserId == userId || HttpContext.Access().IsParent))
            .ExecuteDeleteAsync(ct);
        if (deleted == 0)
        {
            throw new NotFoundException("visit.not_found", "Not found.");
        }

        return await visits.GetAsync(familyId, childId, ct);
    }

    private async Task PersonAsync(Guid familyId, Guid childId, CancellationToken ct)
    {
        if (!await db.Children.AnyAsync(c => c.Id == childId && c.FamilyId == familyId && c.Kind == CareKind.Elder, ct))
        {
            throw new NotFoundException("child.not_found", "Person not found.");
        }
    }
}

public class CareVisitService(HallyDbContext db, TimeProvider clock)
{
    /// <summary>The family is told once when nobody visited for this long (and the rota has visits).</summary>
    public static readonly TimeSpan OverdueAfter = TimeSpan.FromDays(7);

    /// <summary>Family-local hour of the "your turn today" reminder.</summary>
    public const int TurnHour = 10;

    public async Task<VisitsDto> GetAsync(Guid familyId, Guid childId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var today = FamilyTimeZone.LocalDate(now, tz);
        var monday = today.AddDays(-(((int)today.DayOfWeek + 6) % 7));
        var plan = await db.CareVisitPlans.AsNoTracking().Where(p => p.ChildId == childId && p.FamilyId == familyId).ToListAsync(ct);
        var since = now.AddDays(-30);
        var logs = await db.CareVisitLogs.AsNoTracking().Where(l => l.ChildId == childId && l.FamilyId == familyId && l.At >= since)
            .OrderByDescending(l => l.At).Take(100).ToListAsync(ct);
        var lastVisit = await db.CareVisitLogs.AsNoTracking().Where(l => l.ChildId == childId && l.Kind == VisitKind.Visit)
            .MaxAsync(l => (DateTimeOffset?)l.At, ct);
        var lastCall = await db.CareVisitLogs.AsNoTracking().Where(l => l.ChildId == childId && l.Kind == VisitKind.Call)
            .MaxAsync(l => (DateTimeOffset?)l.At, ct);
        var ids = plan.Select(p => p.UserId).Concat(logs.Select(l => l.UserId)).Distinct().ToList();
        var names = await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => ElderTexts.First(u.DisplayName), ct);

        var rows = plan.OrderBy(p => ((int)p.Day + 6) % 7).ThenBy(p => p.Kind).Select(p =>
        {
            var day = monday.AddDays(((int)p.Day + 6) % 7);
            var from = FamilyTimeZone.FromFamilyTime(day.ToDateTime(TimeOnly.MinValue), tz);
            var done = logs.Where(l => l.UserId == p.UserId && l.Kind == p.Kind && l.At >= from).Select(l => (DateTimeOffset?)l.At).LastOrDefault();
            return new VisitPlanDto(p.Id, p.Day.ToString(), p.UserId, names.GetValueOrDefault(p.UserId, ""), p.Kind.ToString(), p.Note, done);
        }).ToList();
        return new VisitsDto(childId, rows, lastVisit, lastCall,
            logs.Select(l => new VisitLogDto(l.Id, l.UserId, names.GetValueOrDefault(l.UserId, ""), l.Kind.ToString(), l.Note, l.At)).ToList());
    }
}

/// <summary>Every minute: at <see cref="CareVisitService.TurnHour"/> on a rota day, "Bugün Annemi arama sırası sende" to that
/// person (unless they already did it today); and once per lapse, "nobody visited for 7 days" to the family.</summary>
public class CareVisitJob(HallyDbContext db, NotificationPublisher publisher, ElderCareService care, TimeProvider clock)
{
    public async Task<int> RunAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var plans = await db.CareVisitPlans.AsNoTracking().Where(p => db.Children.Any(c => c.Id == p.ChildId && c.PausedAt == null)).ToListAsync(ct);
        var added = 0;
        foreach (var group in plans.GroupBy(p => p.ChildId))
        {
            var familyId = group.First().FamilyId;
            var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
            var local = FamilyTimeZone.ToFamilyTime(now, tz);
            if (local.Hour < CareVisitService.TurnHour)
            {
                continue;
            }

            var today = DateOnly.FromDateTime(local.DateTime);
            var person = await db.Children.AsNoTracking().FirstAsync(c => c.Id == group.Key, ct);
            var dayStart = FamilyTimeZone.FromFamilyTime(today.ToDateTime(TimeOnly.MinValue), tz);
            var todays = await db.CareVisitLogs.AsNoTracking().Where(l => l.ChildId == person.Id && l.At >= dayStart).ToListAsync(ct);
            var locales = await db.Users.AsNoTracking().Where(u => group.Select(p => p.UserId).Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.Locale, ct);
            foreach (var turn in group.Where(p => p.Day == today.DayOfWeek))
            {
                if (todays.Any(l => l.UserId == turn.UserId && l.Kind == turn.Kind) || !locales.TryGetValue(turn.UserId, out var locale))
                {
                    continue;
                }

                var key = turn.Kind == VisitKind.Call ? "visit.turn.call" : "visit.turn.visit";
                if (await publisher.AddAsync(turn.UserId, familyId, NotificationKind.VisitTurn, Texts.Get(locale, key, ("person", person.FirstName)),
                        Texts.Get(locale, "visit.turn.body"), null, person.Id, $"visit:turn:{turn.Id:N}:{today:yyyyMMdd}", ct))
                {
                    added++;
                }
            }

            if (group.All(p => p.Kind != VisitKind.Visit))
            {
                continue;
            }

            var last = await db.CareVisitLogs.AsNoTracking().Where(l => l.ChildId == person.Id && l.Kind == VisitKind.Visit)
                .MaxAsync(l => (DateTimeOffset?)l.At, ct);
            var from = last ?? group.Min(p => p.CreatedAt);
            if (now - from < CareVisitService.OverdueAfter)
            {
                continue;
            }

            var days = (int)(now - from).TotalDays;
            foreach (var (id, locale) in await care.WatchersAsync(familyId, person.Id, null, ct))
            {
                if (await publisher.AddAsync(id, familyId, NotificationKind.VisitOverdue,
                        Texts.Get(locale, "visit.overdue.title", ("person", person.FirstName), ("days", days.ToString())),
                        Texts.Get(locale, "visit.overdue.body"), null, person.Id, $"visit:overdue:{person.Id:N}:{from.UtcTicks}:{id:N}", ct))
                {
                    added++;
                }
            }
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return added;
    }
}
