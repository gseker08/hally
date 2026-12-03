using Hally.Api.Features.Notifications;
using Hally.Domain.Billing;
using Hally.Domain.Common;
using Hally.Domain.Notifications;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Billing;

/// <summary>Hourly: two days before a store free trial turns into a paid period, the parent who started it hears
/// so (shown on the paywall as "5. gün seni uyarırız"). Once per trial.</summary>
public class TrialEndingJob(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock, ILogger<TrialEndingJob> logger)
{
    public static readonly TimeSpan Ahead = TimeSpan.FromDays(2);

    public async Task<int> RunAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var until = now + Ahead;
        var due = await db.Subscriptions.AsNoTracking()
            .Where(s => s.InStoreTrial && s.WillRenew && s.ExpiresAt > now && s.ExpiresAt <= until &&
                        (s.TrialStartedByUserId != null || s.PurchasedByUserId != null))
            .Take(500).ToListAsync(ct);
        var sent = 0;
        foreach (var sub in due)
        {
            try
            {
                var userId = sub.TrialStartedByUserId ?? sub.PurchasedByUserId!.Value;
                var user = await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => new { u.Locale }).FirstOrDefaultAsync(ct);
                if (user is null)
                {
                    continue;
                }

                var lang = Locales.Normalize(user.Locale);
                var store = Texts.Get(lang, sub.Source == SubscriptionSource.AppStore ? "billing.store.apple" : "billing.store.google");
                if (await publisher.AddAsync(userId, sub.FamilyId, NotificationKind.TrialEnding,
                        Texts.Get(lang, "billing.trialEnding.title"), Texts.Get(lang, "billing.trialEnding.body", ("store", store)),
                        null, null, $"trial-ending:{sub.Id:N}:{sub.ExpiresAt:yyyyMMdd}", ct))
                {
                    sent++;
                }
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                logger.LogWarning(ex, "Trial ending notification failed");
            }
        }

        if (sent > 0)
        {
            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }

        return sent;
    }
}
