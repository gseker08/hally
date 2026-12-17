using Hally.Api.Features.Proposals;
using Hally.Domain.Billing;
using Hally.Domain.Capture;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Hally.Api.Features.Billing;

/// <summary>Why the paywall opened. Sent to the client in the 402 body and used as the paywall_viewed trigger.</summary>
public static class PaywallTriggers
{
    public const string ScanLimit = "scan_limit";
    public const string AdultLimit = "adult_limit";
    public const string ShareLinkLimit = "share_link_limit";
    public const string ReminderLimit = "advanced_reminder";
    public const string AssistantLimit = "assistant_limit";
    public const string AppBlockLimit = "app_block_limit";
    public const string SiteBlockLimit = "site_block_limit";
    public const string AllowListOnly = "allow_list_only";
    public const string AlbumLimit = "album_limit";
    public const string VaultLimit = "vault_limit";
    public const string WeeklyReport = "weekly_report";
    public const string CalendarSync = "calendar_sync";
    public const string NameIdeas = "name_ideas";
    public const string HealthPhotos = "health_photos";
}

/// <summary>Thrown when an action needs Family Plus. Mapped to 402 with <c>code</c>, <c>trigger</c> and <c>limit</c>.
/// Viewing existing data is never gated: only creating more than the plan allows.</summary>
public class PlanLimitException(string code, string trigger, int limit, string message) : Exception(message)
{
    public string Code { get; } = code;
    public string Trigger { get; } = trigger;
    public int Limit { get; } = limit;
}

/// <summary>The family reached the hidden monthly cap on messages to Hally (Plus: 1,000). Not a paywall: mapped to 429
/// with <c>assistant.monthly_limit</c> and <c>resetsAt</c> (the 1st of next month, family time). The app does not show
/// the number.</summary>
public class AssistantFairUseException(int limit, DateTimeOffset resetsAt)
    : Exception("Messages to Hally are paused for this family until the 1st of next month.")
{
    public const string Code = "assistant.monthly_limit";
    public int Limit { get; } = limit;
    public DateTimeOffset ResetsAt { get; } = resetsAt;
}

public record Usage(int Adults, int ScansThisWeek, int ScansThisMonth, int ActiveShareLinks)
{
    public int AssistantThisWeek { get; init; }
    public int AssistantThisMonth { get; init; }
    public int AlbumPhotos { get; init; }
    public int VaultDocuments { get; init; }
}

public record Entitlement(Plan Plan, SubscriptionState State, PlanLimits Limits, Subscription? Subscription, bool TrialAvailable);

public class EntitlementService(HallyDbContext db, IOptions<BillingOptions> options, TimeProvider clock)
{
    private BillingOptions O => options.Value;

    public async Task<Entitlement> GetAsync(Guid familyId, Guid? userId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var sub = await db.Subscriptions.AsNoTracking().FirstOrDefaultAsync(s => s.FamilyId == familyId, ct);
        var plan = sub?.PlanAt(now, O.Grace) ?? Plan.Free;
        var state = sub?.StateAt(now, O.Grace) ?? SubscriptionState.Free;
        var trialAvailable = !O.FreeLaunch && plan == Plan.Free && sub?.TrialUsed != true &&
                             (userId is null || (!await db.Subscriptions.AnyAsync(s => s.TrialStartedByUserId == userId, ct) &&
                                                 !await OfferGuard.UsedAsync(db, userId.Value, OfferKind.Trial, ct)));
        return new Entitlement(plan, state, O.LimitsFor(plan), sub, trialAvailable);
    }

    public async Task<Usage> UsageAsync(Guid familyId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var (weekStart, monthStart) = await WindowsAsync(familyId, now, ct);
        var scans = db.Captures.Where(c => c.FamilyId == familyId && c.ContentType != null && c.Status != CaptureStatus.Failed);
        return new Usage(
            await db.FamilyMembers.CountAsync(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver, ct),
            await scans.CountAsync(c => c.CreatedAt >= weekStart, ct),
            await scans.CountAsync(c => c.CreatedAt >= monthStart, ct),
            await db.ShareLinks.CountAsync(l => l.FamilyId == familyId && l.RevokedAt == null && l.ExpiresAt > now, ct))
        {
            AssistantThisWeek = await AssistantSinceAsync(familyId, weekStart, ct),
            AssistantThisMonth = await AssistantSinceAsync(familyId, monthStart, ct),
            AlbumPhotos = await AlbumCountAsync(familyId, ct),
            VaultDocuments = await db.VaultDocuments.CountAsync(d => d.FamilyId == familyId, ct),
        };
    }

    /// <summary>The family's current limits (free launch: the Plus limits for everyone).</summary>
    public async Task<PlanLimits> CurrentLimitsAsync(Guid familyId, CancellationToken ct) => (await LimitsAsync(familyId, ct)).Limits;

    /// <summary>Before a message to Hally (typed or spoken). Counts the whole family's messages this week (free plan)
    /// and this month (Plus: a note after 300, a hidden stop at 1,000). Returns the note threshold once it has been
    /// reached this month, else null.</summary>
    public async Task<int?> EnsureCanAskAsync(Guid familyId, CancellationToken ct)
    {
        var (plan, limits) = await LimitsAsync(familyId, ct);
        if (limits.AssistantPerWeek <= 0 && limits.AssistantPerMonth <= 0 && limits.AssistantNoticePerMonth <= 0)
        {
            return null;
        }

        var (weekStart, monthStart) = await WindowsAsync(familyId, clock.GetUtcNow(), ct);
        if (limits.AssistantPerWeek > 0 && !PlanLimits.Allows(limits.AssistantPerWeek, await AssistantSinceAsync(familyId, weekStart, ct)))
        {
            throw new PlanLimitException("plan.assistant_limit", PaywallTriggers.AssistantLimit, limits.AssistantPerWeek,
                $"The {plan} plan includes {limits.AssistantPerWeek} messages to Hally per week.");
        }

        if (limits.AssistantPerMonth <= 0 && limits.AssistantNoticePerMonth <= 0)
        {
            return null;
        }

        var thisMonth = await AssistantSinceAsync(familyId, monthStart, ct);
        if (!PlanLimits.Allows(limits.AssistantPerMonth, thisMonth))
        {
            throw new AssistantFairUseException(limits.AssistantPerMonth, await NextMonthStartAsync(familyId, ct));
        }

        return limits.AssistantNoticePerMonth > 0 && thisMonth >= limits.AssistantNoticePerMonth ? limits.AssistantNoticePerMonth : null;
    }

    /// <summary>Before blocking one more app on a child's devices.</summary>
    public async Task EnsureCanBlockAppAsync(Guid familyId, int alreadyBlocked, CancellationToken ct)
    {
        var (plan, limits) = await LimitsAsync(familyId, ct);
        if (!PlanLimits.Allows(limits.BlockedApps, alreadyBlocked))
        {
            throw new PlanLimitException("plan.app_block_limit", PaywallTriggers.AppBlockLimit, limits.BlockedApps,
                $"The {plan} plan blocks up to {limits.BlockedApps} apps per child.");
        }
    }

    /// <summary>Before blocking one more site for a child.</summary>
    public async Task EnsureCanBlockSiteAsync(Guid familyId, int alreadyBlocked, CancellationToken ct)
    {
        var (plan, limits) = await LimitsAsync(familyId, ct);
        if (!PlanLimits.Allows(limits.BlockedSites, alreadyBlocked))
        {
            throw new PlanLimitException("plan.site_block_limit", PaywallTriggers.SiteBlockLimit, limits.BlockedSites,
                $"The {plan} plan blocks up to {limits.BlockedSites} sites per child.");
        }
    }

    public async Task EnsureCanAddAlbumPhotoAsync(Guid familyId, CancellationToken ct)
    {
        var (plan, limits) = await LimitsAsync(familyId, ct);
        if (!PlanLimits.Allows(limits.AlbumPhotos, await AlbumCountAsync(familyId, ct)))
        {
            throw new PlanLimitException("plan.album_limit", PaywallTriggers.AlbumLimit, limits.AlbumPhotos,
                $"The {plan} plan keeps {limits.AlbumPhotos} photos in the album.");
        }
    }

    public async Task EnsureCanAddVaultDocumentAsync(Guid familyId, CancellationToken ct)
    {
        var (plan, limits) = await LimitsAsync(familyId, ct);
        if (!PlanLimits.Allows(limits.VaultDocuments, await db.VaultDocuments.CountAsync(d => d.FamilyId == familyId, ct)))
        {
            throw new PlanLimitException("plan.vault_limit", PaywallTriggers.VaultLimit, limits.VaultDocuments,
                $"The {plan} plan keeps {limits.VaultDocuments} documents in the vault.");
        }
    }

    /// <summary>Features that are on or off per plan: weekly report, calendar sync, strict device control, name ideas.</summary>
    public async Task EnsureFeatureAsync(Guid familyId, string trigger, CancellationToken ct)
    {
        var (plan, limits) = await LimitsAsync(familyId, ct);
        var on = trigger switch
        {
            PaywallTriggers.WeeklyReport => limits.WeeklyReport,
            PaywallTriggers.CalendarSync => limits.CalendarSync,
            PaywallTriggers.AllowListOnly => limits.StrictDeviceControl,
            PaywallTriggers.NameIdeas => limits.NameIdeas,
            PaywallTriggers.HealthPhotos => limits.HealthPhotos,
            _ => throw new ArgumentOutOfRangeException(nameof(trigger)),
        };
        if (!on)
        {
            throw new PlanLimitException($"plan.{trigger}", trigger, 0, $"The {plan} plan does not include this.");
        }
    }

    /// <summary>Whether the "Süren doldu" lock may close this child's device today: always on Plus; on the free plan
    /// on the first <see cref="PlanLimits.LockDaysPerWeek"/> days of the week it was needed (a day that already locked
    /// stays locked).</summary>
    public async Task<bool> LockAllowedAsync(Guid familyId, Guid childId, DateOnly today, CancellationToken ct)
    {
        var (_, limits) = await LimitsAsync(familyId, ct);
        if (limits.LockDaysPerWeek <= 0)
        {
            return true;
        }

        var monday = today.AddDays(-(((int)today.DayOfWeek + 6) % 7));
        var days = await db.ScreenUsages.AsNoTracking()
            .Where(u => u.ChildId == childId && u.Day >= monday && u.Day <= today && u.LockedAt != null)
            .Select(u => u.Day).ToListAsync(ct);
        return days.Contains(today) || days.Count < limits.LockDaysPerWeek;
    }

    /// <summary>Messages to Hally plus voice messages turned into text ("Metne çevir"): both go to the AI service.</summary>
    private async Task<int> AssistantSinceAsync(Guid familyId, DateTimeOffset since, CancellationToken ct) =>
        await db.ChatMessages.CountAsync(m => m.FamilyId == familyId && m.Role == Hally.Domain.Assistant.ChatRole.User && m.CreatedAt >= since, ct) +
        await db.FamilyMessages.CountAsync(m => m.FamilyId == familyId && m.TranscribedAt >= since, ct) +
        await db.Captures.CountAsync(c => c.FamilyId == familyId && c.Source == Hally.Domain.Capture.CaptureSource.Voice && c.CreatedAt >= since, ct);

    private Task<int> AlbumCountAsync(Guid familyId, CancellationToken ct) =>
        db.AlbumPhotos.CountAsync(p => p.FamilyId == familyId && !p.Removed, ct);

    /// <summary>Before a photo or document scan (text-only captures are not scans).</summary>
    public async Task EnsureCanScanAsync(Guid familyId, CancellationToken ct)
    {
        var (plan, limits) = await LimitsAsync(familyId, ct);
        var usage = await UsageAsync(familyId, ct);
        if (!PlanLimits.Allows(limits.ScansPerWeek, usage.ScansThisWeek))
        {
            throw new PlanLimitException("plan.scan_limit", PaywallTriggers.ScanLimit, limits.ScansPerWeek,
                $"The {plan} plan includes {limits.ScansPerWeek} scans per week.");
        }

        if (!PlanLimits.Allows(limits.ScansPerMonth, usage.ScansThisMonth))
        {
            throw new PlanLimitException("plan.scan_limit", PaywallTriggers.ScanLimit, limits.ScansPerMonth,
                $"The {plan} plan includes {limits.ScansPerMonth} scans per month.");
        }
    }

    /// <summary>Before inviting or adding another adult.</summary>
    public async Task EnsureCanAddAdultAsync(Guid familyId, CancellationToken ct)
    {
        var (plan, limits) = await LimitsAsync(familyId, ct);
        var adults = await db.FamilyMembers.CountAsync(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver, ct);
        if (!PlanLimits.Allows(limits.MaxAdults, adults))
        {
            throw new PlanLimitException("plan.adult_limit", PaywallTriggers.AdultLimit, limits.MaxAdults,
                $"The {plan} plan includes {limits.MaxAdults} adults.");
        }
    }

    public async Task EnsureCanShareAsync(Guid familyId, CancellationToken ct)
    {
        var (plan, limits) = await LimitsAsync(familyId, ct);
        var now = clock.GetUtcNow();
        var active = await db.ShareLinks.CountAsync(l => l.FamilyId == familyId && l.RevokedAt == null && l.ExpiresAt > now, ct);
        if (!PlanLimits.Allows(limits.ActiveShareLinks, active))
        {
            throw new PlanLimitException("plan.share_link_limit", PaywallTriggers.ShareLinkLimit, limits.ActiveShareLinks,
                $"The {plan} plan includes {limits.ActiveShareLinks} active helper links.");
        }
    }

    public async Task EnsureCanRemindAsync(Guid familyId, Guid targetId, CancellationToken ct)
    {
        var (plan, limits) = await LimitsAsync(familyId, ct);
        var scheduled = await db.Reminders.CountAsync(r => r.TargetId == targetId && r.Status == ReminderStatus.Scheduled, ct);
        if (!PlanLimits.Allows(limits.RemindersPerItem, scheduled))
        {
            throw new PlanLimitException("plan.reminder_limit", PaywallTriggers.ReminderLimit, limits.RemindersPerItem,
                $"The {plan} plan includes {limits.RemindersPerItem} reminder(s) per item.");
        }
    }

    private async Task<(Plan Plan, PlanLimits Limits)> LimitsAsync(Guid familyId, CancellationToken ct)
    {
        var sub = await db.Subscriptions.AsNoTracking().FirstOrDefaultAsync(s => s.FamilyId == familyId, ct);
        var plan = sub?.PlanAt(clock.GetUtcNow(), O.Grace) ?? Plan.Free;
        return (plan, O.LimitsFor(plan));
    }

    /// <summary>Midnight on the 1st of next month in the family's time zone: when the monthly allowances renew.</summary>
    private async Task<DateTimeOffset> NextMonthStartAsync(Guid familyId, CancellationToken ct)
    {
        var tz = await db.Families.Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var today = DateOnly.FromDateTime(FamilyTimeZone.ToFamilyTime(clock.GetUtcNow(), tz).DateTime);
        var next = new DateOnly(today.Year, today.Month, 1).AddMonths(1);
        return ProposalEngine.ToUtc(next.ToString("yyyy-MM-dd"), null, TimeZoneInfo.FindSystemTimeZoneById(tz))!.Value;
    }

    /// <summary>Calendar week (Monday) and month in the family's own time zone.</summary>
    private async Task<(DateTimeOffset WeekStart, DateTimeOffset MonthStart)> WindowsAsync(Guid familyId, DateTimeOffset now, CancellationToken ct)
    {
        var tz = await db.Families.Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var zone = TimeZoneInfo.FindSystemTimeZoneById(tz);
        var today = DateOnly.FromDateTime(FamilyTimeZone.ToFamilyTime(now, tz).DateTime);
        var monday = today.AddDays(-(((int)today.DayOfWeek + 6) % 7));
        var first = new DateOnly(today.Year, today.Month, 1);
        return (ProposalEngine.ToUtc(monday.ToString("yyyy-MM-dd"), null, zone)!.Value,
                ProposalEngine.ToUtc(first.ToString("yyyy-MM-dd"), null, zone)!.Value);
    }
}
