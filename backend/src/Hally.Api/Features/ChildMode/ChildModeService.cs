using Hally.Api.Common;
using Hally.Api.Features.Messages;
using Hally.Api.Features.Notifications;
using Hally.Api.Features.Points;
using Hally.Api.Features.ScreenTime;
using Hally.Domain.Activities;
using Hally.Domain.ChildMode;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Habits;
using Hally.Domain.Notifications;
using Hally.Domain.Points;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.ChildMode;

/// <param name="Look">The drawn avatar the parents picked ("girl:peach"), or null for the initial.</param>
public record ChildProfileDto(Guid Id, string FirstName, string Color, bool HasPhoto, string? Look = null);

/// <param name="Kind">Chore or Habit.</param>
/// <param name="State">Todo, Pending (waits for a parent) or Done.</param>
public record ChildItemDto(Guid Id, string Kind, string Title, int Cherries, string State);

public record ChildRewardDto(Guid Id, string Title, int Cost, int? ScreenMinutes);

/// <summary>One grant of extra time today: by a parent (with their first name) or bought with cherries.</summary>
public record ScreenBonusDto(int Minutes, string Source, string? ByName, DateTimeOffset At);

/// <summary>Today's screen time on the child's phone.</summary>
/// <param name="GoalMinutes">The parents' daily limit; null means no limit (never locks).</param>
/// <param name="LimitMinutes">Goal plus today's extra minutes; null without a goal.</param>
/// <param name="UsedSeconds">Today's screen time: what the child's phone measured, or the parents' timer when that
/// counted more (it can include screens the phone doesn't see).</param>
/// <param name="Bedtime">Locked because the bedtime routine is done (until the morning), not because time ran out.</param>
/// <param name="Devices">The child's paired phones and tablets.</param>
/// <param name="LastReportAt">When a paired device last reported its use (only a device whose lock runs reports).</param>
/// <param name="LockPaused">Time is up but the lock stays open today: the free plan's lock days for this week are used
/// (the device must not close on its own count either).</param>
/// <param name="Bonuses">Today's extra time grants, newest first.</param>
/// <param name="IosDevices">Paired iPads and iPhones, where the lock doesn't run yet.</param>
public record ChildScreenDto(DateOnly Day, int? GoalMinutes, int BonusMinutes, int? LimitMinutes, int UsedSeconds, bool Locked,
    bool Bedtime = false, int Devices = 0, DateTimeOffset? LastReportAt = null, bool LockPaused = false,
    IReadOnlyList<ScreenBonusDto>? Bonuses = null, int IosDevices = 0)
{
    /// <summary>Minutes left today; null without a limit.</summary>
    public int? LeftMinutes => LimitMinutes is { } l ? Math.Max(0, (l * 60 - UsedSeconds + 59) / 60) : null;
}

/// <param name="NextBonusIn">Days still needed for the next streak bonus.</param>
/// <param name="OfflineKey">What the device checks a parent's extra-time code with while it has no internet (<see cref="ScreenCodes"/>).</param>
public record ChildHomeDto(
    ChildProfileDto Child,
    string FamilyName,
    int Balance,
    int WeekCherries,
    int StreakDays,
    int NextBonusIn,
    bool RequireApproval,
    IReadOnlyList<ChildItemDto> Today,
    IReadOnlyList<ChildRewardDto> Rewards,
    ChildScreenDto Screen,
    string? TodayMood = null,
    Hally.Api.Features.Bedtime.ChildBedtimeDto? Bedtime = null,
    IReadOnlyList<Hally.Api.Features.Exams.ChildExamDto>? Exams = null,
    Hally.Api.Features.School.ChildSchoolDto? School = null,
    IReadOnlyList<Hally.Api.Features.SpecialDays.SpecialDayDto>? SpecialDays = null,
    IReadOnlyList<Hally.Api.Features.Prep.PrepListDto>? Prep = null,
    int Earned = 0,
    IReadOnlyList<string>? Badges = null,
    Hally.Api.Features.Expecting.SiblingCountdownDto? Sibling = null,
    string? OfflineKey = null);

public record ClaimDto(Guid Id, Guid ChildId, string ChildName, string Kind, string Title, int Cherries, DateOnly Day, DateTimeOffset At);

/// <summary>
/// Child mode: what a paired child phone sees and does (today's chores and habits, the cherry jar, rewards, screen
/// time) and the parent side of it (approvals, extra minutes). Cherries are the same ledger as the parents' chore
/// board (<see cref="PointEntry"/>).
/// </summary>
public class ChildModeService(
    HallyDbContext db,
    NotificationPublisher publisher,
    IHubContext<ChatHub, IChatClient> hub,
    TimeProvider clock,
    Hally.Api.Features.Bedtime.BedtimeService bedtime,
    Hally.Api.Features.School.SchoolReader school,
    Hally.Api.Features.SpecialDays.SpecialDayService specialDays,
    Hally.Api.Features.Prep.PrepService prep,
    Hally.Api.Features.Expecting.PregnancyService pregnancies,
    ScreenTimeService screenTime,
    ChildDevicePush devicePush,
    ExtraTime extraTime,
    ScreenCodes screenCodes,
    Billing.EntitlementService entitlements,
    ILogger<ChildModeService> logger)
{
    public async Task<ChildHomeDto> HomeAsync(Guid familyId, Guid childId, CancellationToken ct)
    {
        var family = await db.Families.AsNoTracking().FirstAsync(f => f.Id == familyId, ct);
        var child = await db.Children.AsNoTracking().FirstAsync(c => c.Id == childId && c.FamilyId == familyId, ct);
        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), family.TimeZoneId);
        var weekStart = today.AddDays(-(((int)today.DayOfWeek + 6) % 7));

        var entries = await db.PointEntries.AsNoTracking().Where(p => p.ChildId == childId)
            .Select(p => new { p.Kind, p.Points, p.Day, p.ChoreId, p.HabitId }).ToListAsync(ct);
        var balance = entries.Sum(e => e.Points);
        var week = entries.Where(e => e.Points > 0 && e.Kind != PointKind.Allowance && e.Day >= weekStart).Sum(e => e.Points);
        var ledger = entries.Select(e => (e.Kind, e.Points, e.Day)).ToList();
        var activeDays = ActiveDays(ledger);
        var streak = CherryStreak.Length(activeDays, today);

        var pending = await db.ChildClaims.AsNoTracking()
            .Where(c => c.ChildId == childId && c.Day == today && c.Status == ClaimStatus.Pending).Select(c => c.ItemId).ToListAsync(ct);
        var choresDone = entries.Where(e => e.Day == today && e.ChoreId != null).Select(e => e.ChoreId!.Value).ToHashSet();
        var habitsDone = await db.HabitChecks.AsNoTracking().Where(h => h.FamilyId == familyId && h.Day == today).Select(h => h.HabitId).ToListAsync(ct);

        string State(Guid id, bool done) => done ? "Done" : pending.Contains(id) ? "Pending" : "Todo";

        var chores = await db.Chores.AsNoTracking().Where(c => c.FamilyId == familyId && (c.ChildId == null || c.ChildId == childId))
            .OrderBy(c => c.CreatedAt).ToListAsync(ct);
        var habits = (await db.Habits.AsNoTracking().Where(h => h.ChildId == childId).OrderBy(h => h.CreatedAt).ToListAsync(ct))
            .Where(h => h.IsScheduled(today));
        var items = chores.Select(c => new ChildItemDto(c.Id, "Chore", c.Title, c.Points, State(c.Id, choresDone.Contains(c.Id))))
            .Concat(habits.Select(h => new ChildItemDto(h.Id, "Habit", h.Title, 1, State(h.Id, habitsDone.Contains(h.Id)))))
            .ToList();
        var rewards = await db.Rewards.AsNoTracking().Where(r => r.FamilyId == familyId).OrderBy(r => r.Cost)
            .Select(r => new ChildRewardDto(r.Id, r.Title, r.Cost, r.ScreenMinutes)).ToListAsync(ct);

        return new ChildHomeDto(
            new ChildProfileDto(child.Id, child.FirstName, child.Color, child.PhotoKey is not null, child.Look),
            family.Name, balance, week, streak, CherryStreak.BonusEvery - streak % CherryStreak.BonusEvery,
            family.RequireChildApproval, items, rewards, await ScreenAsync(child, today, ct),
            (await db.MoodChecks.AsNoTracking().Where(m => m.ChildId == childId && m.Day == today).Select(m => (Hally.Domain.Mood.Mood?)m.Mood).FirstOrDefaultAsync(ct))?.ToString(),
            await bedtime.ChildAsync(childId, family.TimeZoneId, ct),
            await ExamsAsync(childId, today, ct),
            await school.ChildAsync(familyId, childId, family.TimeZoneId, ct),
            await specialDays.ForChildAsync(familyId, ct),
            await prep.ForChildAsync(familyId, childId, family.TimeZoneId, ct),
            ChildBadges.Earned(ledger),
            ChildBadges.Compute(ledger, activeDays),
            child.IsElder ? null : await pregnancies.ForChildAsync(familyId, family.TimeZoneId, ct),
            child.IsElder ? null : screenCodes.Key(childId));
    }

    /// <summary>The child says "Yaptım!". With approval on it waits for a parent, otherwise the cherries land at once.
    /// Doing it twice, or something already ticked by a parent, changes nothing.</summary>
    /// <param name="lang">For a built-in title (a screen-free idea, the packed bag): which language it is saved in.
    /// Null uses the parents' language.</param>
    public async Task MarkDoneAsync(Guid familyId, Guid childId, ClaimKind kind, Guid itemId, CancellationToken ct, string? lang = null)
    {
        lang ??= await ParentsLanguageAsync(familyId, ct);
        var family = await db.Families.AsNoTracking().FirstAsync(f => f.Id == familyId, ct);
        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, family.TimeZoneId);
        string title;
        int points;
        if (kind == ClaimKind.Chore)
        {
            var chore = await db.Chores.AsNoTracking().FirstOrDefaultAsync(c => c.Id == itemId && c.FamilyId == familyId && (c.ChildId == null || c.ChildId == childId), ct)
                        ?? throw new NotFoundException("chore.not_found", "Chore not found.");
            if (await db.PointEntries.AnyAsync(p => p.ChoreId == itemId && p.ChildId == childId && p.Day == today, ct))
            {
                return;
            }

            (title, points) = (chore.Title, chore.Points);
        }
        else if (kind == ClaimKind.Study)
        {
            var exam = await db.Exams.AsNoTracking().FirstOrDefaultAsync(e => e.Id == itemId && e.ChildId == childId && e.FamilyId == familyId, ct)
                       ?? throw new NotFoundException("exam.not_found", "Exam not found.");
            if (exam.Date < today)
            {
                throw new DomainException("exam.past", "This exam is over.");
            }

            (title, points) = (exam.Subject, StudyCherries);
        }
        else if (kind == ClaimKind.Bag)
        {
            (title, points) = ("🎒 " + Texts.Get(lang, "child.bagPacked"), BagCherries);
        }
        else if (kind == ClaimKind.Activity)
        {
            if (ActivityCatalog.Find(itemId) is { } idea)
            {
                (title, points) = (idea.Title(lang), idea.Cherries);
            }
            else
            {
                var own = await db.FamilyActivities.AsNoTracking().FirstOrDefaultAsync(a => a.Id == itemId && a.FamilyId == familyId, ct)
                          ?? throw new NotFoundException("activity.not_found", "Idea not found.");
                (title, points) = (own.Title, own.Cherries);
            }

            if (await db.ChildClaims.CountAsync(c => c.ChildId == childId && c.Kind == ClaimKind.Activity && c.Day == today && c.Status != ClaimStatus.Rejected, ct)
                >= ActivityCatalog.DailyLimit
                && !await db.ChildClaims.AnyAsync(c => c.ChildId == childId && c.ItemId == itemId && c.Day == today && c.Status != ClaimStatus.Rejected, ct))
            {
                throw new DomainException("activity.daily_limit", $"At most {ActivityCatalog.DailyLimit} ideas a day.");
            }
        }
        else
        {
            var habit = await db.Habits.AsNoTracking().FirstOrDefaultAsync(h => h.Id == itemId && h.ChildId == childId, ct)
                        ?? throw new NotFoundException("habit.not_found", "Habit not found.");
            if (!habit.IsScheduled(today))
            {
                throw new DomainException("habit.not_today", "This habit is not for today.");
            }

            if (await db.HabitChecks.AnyAsync(h => h.HabitId == itemId && h.Day == today, ct))
            {
                return;
            }

            (title, points) = (habit.Title, 1);
        }

        if (await db.ChildClaims.AnyAsync(c => c.ChildId == childId && c.ItemId == itemId && c.Day == today && c.Status != ClaimStatus.Rejected, ct))
        {
            return;
        }

        var claim = new ChildClaim(familyId, childId, kind, itemId, title, points, today, now);
        db.ChildClaims.Add(claim);
        if (!family.RequireChildApproval)
        {
            claim.Decide(true, null, now);
            await CreditAsync(claim, null, today, now, ct);
        }

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            // A double tap or a parent ticking it at the same moment: the unique indexes kept one.
            db.ChangeTracker.Clear();
            return;
        }

        if (family.RequireChildApproval)
        {
            await NotifyParentsAsync(familyId, NotificationKind.ChildClaim, childId,
                (lang, name) => ($"{name}: {title} ✓", Texts.Get(lang, "child.claim.body", ("count", points))),
                $"claim:{claim.Id:N}", ct);
        }

        await AnnounceAsync(familyId, ct);
    }

    /// <summary>Cherries for one approved "Çalıştım" before an exam.</summary>
    public const int StudyCherries = 1;

    /// <summary>Cherries for an approved "Çantam hazır".</summary>
    public const int BagCherries = 1;

    private async Task<IReadOnlyList<Hally.Api.Features.Exams.ChildExamDto>> ExamsAsync(Guid childId, DateOnly today, CancellationToken ct)
    {
        var until = today.AddDays(Hally.Api.Features.Exams.ExamService.ChildAheadDays);
        var exams = await db.Exams.AsNoTracking().Where(e => e.ChildId == childId && e.Date >= today && e.Date <= until)
            .OrderBy(e => e.Date).ThenBy(e => e.CreatedAt).ToListAsync(ct);
        if (exams.Count == 0)
        {
            return [];
        }

        var ids = exams.Select(e => e.Id).ToList();
        var now = clock.GetUtcNow();
        var sessions = await db.StudySessions.AsNoTracking().Where(s => s.ExamId != null && ids.Contains(s.ExamId.Value)).ToListAsync(ct);
        var claims = await db.ChildClaims.AsNoTracking()
            .Where(c => c.ChildId == childId && c.Kind == ClaimKind.Study && c.Day == today && ids.Contains(c.ItemId) && c.Status != ClaimStatus.Rejected)
            .Select(c => new { c.ItemId, c.Status }).ToListAsync(ct);
        return exams.Select(e =>
        {
            var claim = claims.FirstOrDefault(c => c.ItemId == e.Id);
            var seconds = (int)sessions.Where(s => s.ExamId == e.Id).Sum(s => (s.CountsUntil(now) - s.StartedAt).TotalSeconds);
            return new Hally.Api.Features.Exams.ChildExamDto(e.Id, e.Subject, e.Topics, e.Date, e.Slot, e.Date.DayNumber - today.DayNumber, seconds,
                claim is null ? "Todo" : claim.Status == ClaimStatus.Pending ? "Pending" : "Done");
        }).ToList();
    }

    public async Task<IReadOnlyList<ClaimDto>> PendingAsync(Guid familyId, CancellationToken ct)
    {
        return await db.ChildClaims.AsNoTracking().Where(c => c.FamilyId == familyId && c.Status == ClaimStatus.Pending)
            .OrderBy(c => c.CreatedAt)
            .Join(db.Children.AsNoTracking(), c => c.ChildId, ch => ch.Id,
                (c, ch) => new ClaimDto(c.Id, c.ChildId, ch.FirstName, c.Kind.ToString(), c.Title, c.Points, c.Day, c.CreatedAt))
            .ToListAsync(ct);
    }

    public async Task DecideAsync(Guid familyId, Guid claimId, bool approve, Guid userId, CancellationToken ct)
    {
        var claim = await db.ChildClaims.FirstOrDefaultAsync(c => c.Id == claimId && c.FamilyId == familyId, ct)
                    ?? throw new NotFoundException("claim.not_found", "Not found.");
        var now = clock.GetUtcNow();
        claim.Decide(approve, userId, now);
        if (approve)
        {
            var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
            await CreditAsync(claim, userId, FamilyTimeZone.LocalDate(now, tz), now, ct);
        }

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateConcurrencyException)
        {
            // The other parent (or a second tap) answered first; its answer and cherries stand.
            db.ChangeTracker.Clear();
            throw new DomainException("claim.decided", "This was already answered.");
        }

        await AnnounceAsync(familyId, ct);
    }

    /// <summary>Spends cherries. An extra-screen-time reward adds its minutes to today's limit at once; parents get a
    /// note either way (an outing or pocket money is theirs to hand over).</summary>
    public async Task RedeemAsync(Guid familyId, Guid childId, Guid rewardId, CancellationToken ct)
    {
        var reward = await db.Rewards.FirstOrDefaultAsync(r => r.Id == rewardId && r.FamilyId == familyId, ct)
                     ?? throw new NotFoundException("reward.not_found", "Reward not found.");
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, tz);
        await using (var tx = await db.Database.BeginTransactionAsync(System.Data.IsolationLevel.Serializable, ct))
        {
            var balance = await db.PointEntries.Where(p => p.ChildId == childId).SumAsync(p => p.Points, ct);
            db.PointEntries.Add(PointEntry.ForReward(reward, childId, balance, null, today, now));
            if (reward.ScreenMinutes is { } minutes)
            {
                await extraTime.AddAsync(familyId, childId, today, minutes, BonusSource.Reward, null, now, ct);
            }

            await db.SaveChangesAsync(ct);
            await tx.CommitAsync(ct);
        }

        await NotifyParentsAsync(familyId, NotificationKind.ChildReward, childId,
            (lang, name) => reward.ScreenMinutes is { } m
                ? (Texts.Get(lang, "child.reward.screenTitle", ("name", name), ("minutes", m)), Texts.Get(lang, "child.reward.screenBody", ("count", reward.Cost), ("reward", reward.Title)))
                : ($"{name}: {reward.Title}", Texts.Get(lang, "child.reward.body", ("count", reward.Cost))),
            $"redeem:{Guid.NewGuid():N}", ct);
        await AnnounceAsync(familyId, ct);
    }

    /// <summary>The child's phone reports today's measured screen time. The first report at or over the limit tells
    /// the parents that the phone locked.</summary>
    public async Task<ChildScreenDto> ReportUsageAsync(Guid familyId, Guid childId, int seconds, IReadOnlyList<UsedScreenCode> codes, CancellationToken ct)
    {
        var child = await db.Children.AsNoTracking().FirstAsync(c => c.Id == childId && c.FamilyId == familyId, ct);
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, tz);
        var usage = await db.ScreenUsages.FirstOrDefaultAsync(u => u.ChildId == childId && u.Day == today, ct);
        if (usage is null)
        {
            usage = new ScreenUsage(familyId, childId, today, now);
            db.ScreenUsages.Add(usage);
        }

        usage.Report(seconds, now);
        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            // Two reports raced to create today's row; the next report updates it.
            db.ChangeTracker.Clear();
        }

        // Before the lock is decided, so the device doesn't close on time a parent already gave with a code.
        await screenCodes.RedeemAsync(familyId, childId, codes, today, ct);
        var screen = await ScreenAsync(child, today, ct);
        if (screen.Locked && !screen.Bedtime)
        {
            var row = await db.ScreenUsages.FirstOrDefaultAsync(u => u.ChildId == childId && u.Day == today, ct);
            if (row?.MarkLocked(now) == true)
            {
                await db.SaveChangesAsync(ct);
            }
        }

        if (screen.LockPaused)
        {
            await NotifyParentsAsync(familyId, NotificationKind.ScreenTimeGoal, childId,
                (lang, name) => (Texts.Get(lang, "child.limitReached.title", ("name", name)), Texts.Get(lang, "child.limitReached.body")),
                $"limit:{childId:N}:{today:yyyyMMdd}:{screen.LimitMinutes}", ct);
        }
        else if (screen.Locked)
        {
            await NotifyParentsAsync(familyId, NotificationKind.ScreenTimeGoal, childId,
                (lang, name) => (Texts.Get(lang, "child.locked.title", ("name", name)), Texts.Get(lang, "child.locked.body")),
                $"lock:{childId:N}:{today:yyyyMMdd}:{screen.LimitMinutes}", ct);
        }

        return screen;
    }

    public async Task<ChildScreenDto> GrantAsync(Guid familyId, Guid childId, int minutes, Guid userId, CancellationToken ct)
    {
        var child = await db.Children.AsNoTracking().FirstOrDefaultAsync(c => c.Id == childId && c.FamilyId == familyId, ct)
                    ?? throw new NotFoundException("child.not_found", "Child not found.");
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var now = clock.GetUtcNow();
        var today = FamilyTimeZone.LocalDate(now, tz);
        await extraTime.AddAsync(familyId, childId, today, minutes, BonusSource.Parent, userId, now, ct);
        await db.SaveChangesAsync(ct);
        // Extra time answers the child's waiting "more time" request, so the next "Süre iste" is a new request.
        await db.ChildAsks.Where(a => a.ChildId == childId && a.Day == today && a.Status == Hally.Domain.Asks.AskStatus.Pending && a.ScreenMinutes != null)
            .ExecuteUpdateAsync(s => s.SetProperty(a => a.Status, Hally.Domain.Asks.AskStatus.Yes).SetProperty(a => a.AnsweredByUserId, userId)
                .SetProperty(a => a.AnsweredAt, now), ct);
        await devicePush.BonusGivenAsync(familyId, childId, userId, minutes, ct);
        return await ScreenAsync(child, today, ct);
    }

    public async Task<ChildScreenDto> ScreenAsync(Guid familyId, Guid childId, CancellationToken ct)
    {
        var child = await db.Children.AsNoTracking().FirstOrDefaultAsync(c => c.Id == childId && c.FamilyId == familyId, ct)
                    ?? throw new NotFoundException("child.not_found", "Child not found.");
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        return await ScreenAsync(child, FamilyTimeZone.LocalDate(clock.GetUtcNow(), tz), ct);
    }

    private async Task<ChildScreenDto> ScreenAsync(Child child, DateOnly today, CancellationToken ct)
    {
        var usage = await db.ScreenUsages.AsNoTracking().Where(u => u.ChildId == child.Id && u.Day == today)
            .Select(u => new { u.Seconds, u.UpdatedAt }).FirstOrDefaultAsync(ct);
        // The parents' timer may count screens the phone doesn't see (TV, another tablet): the larger total counts.
        // Taking the larger, not the sum, keeps a timed tablet session from counting twice.
        var timer = (await screenTime.StatusAsync(child.FamilyId, child.Id, ct)).TodaySeconds;
        var used = Math.Max(usage?.Seconds ?? 0, timer);
        var platforms = await db.ChildDevices.AsNoTracking().Where(d => d.ChildId == child.Id && d.RevokedAt == null).Select(d => d.Platform).ToListAsync(ct);
        var devices = platforms.Count;
        var iosDevices = platforms.Count(p => p == "ios");
        // Today's grants, newest first, so the parents see each one (when, how much, who).
        var grants = await db.ScreenBonuses.AsNoTracking().Where(b => b.ChildId == child.Id && b.Day == today)
            .GroupJoin(db.Users.AsNoTracking(), b => b.ByUserId, u => u.Id, (b, us) => new { b, us })
            .SelectMany(x => x.us.DefaultIfEmpty(), (x, u) => new { x.b.Minutes, x.b.Source, x.b.CreatedAt, Name = u == null ? null : u.DisplayName })
            .ToListAsync(ct);
        // Catch-up minutes (time already used past the limit when extra time came) count toward the limit but are not
        // extra time anyone gave, so "Bugün verilen ek süre" and the list leave them out.
        var bonus = grants.Where(g => g.Source != BonusSource.CatchUp).Sum(g => g.Minutes);
        var catchUp = grants.Where(g => g.Source == BonusSource.CatchUp).Sum(g => g.Minutes);
        var bonuses = grants.Where(g => g.Source != BonusSource.CatchUp).OrderByDescending(g => g.CreatedAt)
            .Select(g => new ScreenBonusDto(g.Minutes, g.Source.ToString(), g.Name?.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault(), g.CreatedAt))
            .ToList();
        int? limit = child.DailyScreenMinutes is { } goal ? goal + bonus + catchUp : null;
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == child.FamilyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var night = await bedtime.NightLockedAsync(child.Id, tz, ct);
        var timeUp = limit is { } l && used >= l * 60;
        // The free plan locks on a few days a week; on the others time still counts and the parents still hear.
        var paused = timeUp && !night && !await entitlements.LockAllowedAsync(child.FamilyId, child.Id, today, ct);
        return new ChildScreenDto(today, child.DailyScreenMinutes, bonus, limit, used, night || (timeUp && !paused), night,
            devices, usage?.UpdatedAt, paused, bonuses, iosDevices);
    }

    /// <summary>Adds the claim's cherries (and the habit tick) unless a parent already ticked it, then the streak bonus
    /// when today completes seven days in a row. Caller saves.</summary>
    private async Task CreditAsync(ChildClaim claim, Guid? userId, DateOnly today, DateTimeOffset now, CancellationToken ct)
    {
        if (claim.Kind == ClaimKind.Study)
        {
            db.PointEntries.Add(PointEntry.ForExam(claim.FamilyId, claim.ChildId, claim.Title, claim.Points, userId, claim.Day, now));
            return;
        }

        if (claim.Kind == ClaimKind.Bag)
        {
            db.PointEntries.Add(PointEntry.ForBag(claim.FamilyId, claim.ChildId, claim.Points, userId, claim.Day, now));
            return;
        }

        if (claim.Kind == ClaimKind.Activity)
        {
            db.PointEntries.Add(PointEntry.ForActivity(claim.FamilyId, claim.ChildId, claim.Title, claim.Points, userId, claim.Day, now));
        }
        else if (claim.Kind == ClaimKind.Chore)
        {
            if (!await db.PointEntries.AnyAsync(p => p.ChoreId == claim.ItemId && p.ChildId == claim.ChildId && p.Day == claim.Day, ct))
            {
                var exists = await db.Chores.AnyAsync(c => c.Id == claim.ItemId, ct);
                db.PointEntries.Add(PointEntry.ForChoreClaim(claim.FamilyId, claim.ChildId, exists ? claim.ItemId : null, claim.Title, claim.Points, userId, claim.Day, now));
            }
        }
        else
        {
            var habit = await db.Habits.FirstOrDefaultAsync(h => h.Id == claim.ItemId, ct);
            if (habit is not null && !await db.HabitChecks.AnyAsync(h => h.HabitId == habit.Id && h.Day == claim.Day, ct))
            {
                db.HabitChecks.Add(new HabitCheck(habit, claim.Day, userId, now));
            }

            if (habit is null || !await db.PointEntries.AnyAsync(p => p.HabitId == habit.Id && p.Day == claim.Day, ct))
            {
                db.PointEntries.Add(PointEntry.ForHabit(claim.FamilyId, claim.ChildId, habit?.Id, claim.Title, userId, claim.Day, now));
            }
        }

        // The streak counts days with cherries earned, including the one being added now.
        var since = today.AddDays(-400);
        var earned = await db.PointEntries.AsNoTracking()
            .Where(p => p.ChildId == claim.ChildId && p.Day >= since && (p.Kind == PointKind.Chore || p.Kind == PointKind.Habit || p.Kind == PointKind.Activity) && p.Points > 0)
            .Select(p => p.Day).Distinct().ToListAsync(ct);
        var days = earned.ToHashSet();
        days.Add(claim.Day);
        var streak = CherryStreak.Length(days, today);
        if (streak > 0 && streak % CherryStreak.BonusEvery == 0
            && !await db.PointEntries.AnyAsync(p => p.ChildId == claim.ChildId && p.Kind == PointKind.Bonus && p.Day == today, ct)
            && !db.ChangeTracker.Entries<PointEntry>().Any(x => x.Entity.ChildId == claim.ChildId && x.Entity.Kind == PointKind.Bonus))
        {
            db.PointEntries.Add(PointEntry.ForStreakBonus(claim.FamilyId, claim.ChildId, streak, today, now));
        }
    }

    private static HashSet<DateOnly> ActiveDays(IEnumerable<(PointKind Kind, int Points, DateOnly Day)> entries) =>
        entries.Where(e => e.Points > 0 && e.Kind is PointKind.Chore or PointKind.Habit or PointKind.Activity).Select(e => e.Day).ToHashSet();

    /// <summary>The language of the family's first parent, for texts saved once for everyone (claim titles).</summary>
    private async Task<string> ParentsLanguageAsync(Guid familyId, CancellationToken ct) =>
        Locales.Normalize(await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver)
            .OrderBy(m => m.CreatedAt).Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => u.Locale).FirstOrDefaultAsync(ct));

    /// <summary>Tells the parents that a child's phone left child mode with their PIN.</summary>
    public Task DeviceExitedAsync(ChildDevice device, CancellationToken ct) =>
        NotifyParentsAsync(device.FamilyId, NotificationKind.ChildDeviceExited, device.ChildId,
            (lang, name) => (Texts.Get(lang, "child.exited.title", ("name", name)), Texts.Get(lang, "child.exited.body")),
            $"child-exit:{device.Id:N}", ct);

    /// <summary>One inbox entry (and push) per parent; caregivers are not asked. Best effort.</summary>
    private async Task NotifyParentsAsync(Guid familyId, NotificationKind kind, Guid childId,
        Func<string, string, (string Title, string Body)> text, string dedup, CancellationToken ct)
    {
        try
        {
            var name = await db.Children.AsNoTracking().Where(c => c.Id == childId).Select(c => c.FirstName).FirstAsync(ct);
            var parents = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct);
            var added = false;
            foreach (var p in parents)
            {
                var (title, body) = text(Locales.Normalize(p.Locale), name);
                added |= await publisher.AddAsync(p.Id, familyId, kind, title, body, null, childId, $"{dedup}:{p.Id:N}", ct);
            }

            if (added)
            {
                await db.SaveChangesAsync(ct);
                await publisher.FlushPushAsync(ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Child mode notification failed");
        }
    }

    private async Task AnnounceAsync(Guid familyId, CancellationToken ct)
    {
        try
        {
            var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).Select(m => m.UserId).ToListAsync(ct);
            await hub.Clients.Groups(members.Select(ChatHub.UserGroup).ToList()).PointsChanged(new PointsEvent(familyId));
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Realtime points event failed");
        }
    }
}
