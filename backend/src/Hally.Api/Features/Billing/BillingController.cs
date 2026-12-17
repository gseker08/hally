using System.Text;
using System.Text.Json;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Proposals;
using Hally.Domain.Billing;
using Hally.Domain.Families;
using Hally.Infrastructure.Analytics;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Hally.Api.Features.Billing;

public record PlanLimitsDto(int MaxAdults, int ScansPerWeek, int ScansPerMonth, int ActiveShareLinks, int RemindersPerItem,
    int AssistantPerWeek = 0, int LockDaysPerWeek = 0, int BlockedApps = 0, int BlockedSites = 0, int AlbumPhotos = 0, int VaultDocuments = 0,
    bool WeeklyReport = true, bool CalendarSync = true, bool StrictDeviceControl = true, bool NameIdeas = true, bool HealthPhotos = true);
public record ProductDto(string Id, string Period, IReadOnlyDictionary<string, string> FallbackPrices);
public record CampaignDto(DateTimeOffset EndsAt, string ProductId, IReadOnlyDictionary<string, string> PricesAfter);
public record CatalogDto(IReadOnlyList<ProductDto> Products, int TrialDays, PlanLimitsDto Free, PlanLimitsDto Plus, IReadOnlyList<string> Stores,
    CampaignDto? Campaign = null);
public record UsageDto(int Adults, int ScansThisWeek, int ScansThisMonth, int ActiveShareLinks, int AssistantThisWeek = 0, int AlbumPhotos = 0, int VaultDocuments = 0);

public record EntitlementDto(
    string Plan,
    string State,
    string? Source,
    string? ProductId,
    DateTimeOffset? ExpiresAt,
    bool WillRenew,
    bool TrialAvailable,
    bool PurchasedByMe,
    PlanLimitsDto Limits,
    UsageDto Usage,
    bool SellingEnabled,
    string? PurchasedByName = null,
    bool PurchasedByInFamily = false,
    bool CanPurchase = false,
    DateTimeOffset? GiftUntil = null,
    string? StoreAccountToken = null);

public record PurchaseRequest(SubscriptionSource Store, string ProductId, string Token);

[ApiController]
[Authorize]
public class BillingController(
    HallyDbContext db,
    EntitlementService entitlements,
    SubscriptionUpdater updater,
    IOptions<BillingOptions> options,
    StoreVerification verification,
    IAnalytics analytics,
    TimeProvider clock) : ControllerBase
{
    /// <summary>Product ids and plan limits. Prices come from the store SDK on the device.</summary>
    [HttpGet("api/v1/billing/catalog")]
    public CatalogDto Catalog()
    {
        var o = options.Value;
        var stores = new List<string>();
        if (o.Apple.IsConfigured || verification.SandboxEnabled)
        {
            stores.Add(nameof(SubscriptionSource.AppStore));
        }

        if (o.Google.IsConfigured || verification.SandboxEnabled)
        {
            stores.Add(nameof(SubscriptionSource.GooglePlay));
        }

        var c = o.Campaign;
        var campaign = c.IsActive(clock.GetUtcNow(), o.FreeLaunch) ? new CampaignDto(c.EndsAt!.Value, c.ProductId, c.PricesAfter) : null;
        return new CatalogDto(
            o.EffectiveProducts.Select(p => new ProductDto(p.Id, p.Period,
                campaign is not null && p.Id == campaign.ProductId && c.LaunchPrices.Count > 0 ? c.LaunchPrices : p.FallbackPrices)).ToList(),
            o.TrialDays,
            ToDto(o.LimitsFor(Plan.Free)),
            ToDto(o.LimitsFor(Plan.Plus)),
            stores,
            campaign);
    }

    [CaregiverAllowed]
    [HttpGet("api/v1/families/{familyId:guid}/entitlements")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<EntitlementDto> Get(Guid familyId, CancellationToken ct) => await Build(familyId, ct);

    /// <summary>Starts the 7-day Family Plus trial. Once per family, and once per adult across families.</summary>
    [HttpPost("api/v1/families/{familyId:guid}/subscription/trial")]
    [Authorize(Policy = Policies.FamilyMember)]
    [Idempotent]
    public async Task<EntitlementDto> StartTrial(Guid familyId, CancellationToken ct)
    {
        var userId = User.UserId();
        var current = await entitlements.GetAsync(familyId, userId, ct);
        if (!current.TrialAvailable)
        {
            throw new Domain.Common.DomainException("billing.trial_unavailable",
                current.Plan == Plan.Plus ? "This family already has Family Plus." : "The free trial was already used.");
        }

        var sub = await db.Subscriptions.FirstOrDefaultAsync(s => s.FamilyId == familyId, ct);
        if (sub is null)
        {
            sub = new Subscription(familyId);
            db.Subscriptions.Add(sub);
        }

        sub.StartTrial(userId, clock.GetUtcNow(), TimeSpan.FromDays(Math.Clamp(options.Value.TrialDays, 1, 31)));
        await OfferGuard.RecordAsync(db, userId, OfferKind.Trial, clock.GetUtcNow(), ct);
        analytics.Track(AnalyticsEvents.TrialStarted, userId, familyId);
        await db.SaveChangesAsync(ct);
        return await Build(familyId, ct);
    }

    /// <summary>Registers a store purchase made on the device. The store is asked directly; the request body is only a pointer.
    /// Also used for "restore purchases".</summary>
    [HttpPost("api/v1/families/{familyId:guid}/subscription/purchases")]
    [Authorize(Policy = Policies.FamilyMember)]
    [Idempotent]
    public async Task<EntitlementDto> Purchase(Guid familyId, PurchaseRequest request, CancellationToken ct)
    {
        if (request.Store is not (SubscriptionSource.AppStore or SubscriptionSource.GooglePlay) ||
            string.IsNullOrWhiteSpace(request.Token) || request.Token.Length > 1000)
        {
            throw new Domain.Common.DomainException("billing.purchase_invalid", "Unknown store or purchase token.");
        }

        var purchase = await verification.VerifyAsync(request.Store, request.Token.Trim(), ct);
        if (purchase is null || purchase.ExpiresAt <= clock.GetUtcNow())
        {
            throw new Domain.Common.DomainException("billing.purchase_not_found", "The store does not show an active Family Plus purchase.");
        }

        var userId = User.UserId();
        var now = clock.GetUtcNow();
        if (!StoreAccount.Allows(purchase, userId))
        {
            // Bought by another Hally account: its transaction id or token alone does not unlock Plus here.
            throw new ConflictException("billing.purchase_in_use", "This purchase belongs to another account.");
        }

        // One plan per family: while a parent's renewing subscription covers the family, nobody else pays again.
        // The same purchase coming back (restore, renewal) is fine, and so is a new one once the payer left or cancelled.
        var current = await db.Subscriptions.AsNoTracking().FirstOrDefaultAsync(s => s.FamilyId == familyId, ct);
        if (current is not null && current.StoreReference != purchase.StoreReference &&
            current.IsRenewingStorePlan(now, options.Value.Grace) && await IsParentOf(current.FamilyId, current.PurchasedByUserId, ct))
        {
            throw new ConflictException("billing.family_already_plus", "Family Plus already covers this family.");
        }

        // A purchase unlocks one family. Its payer can take it along after leaving that family; nobody else can.
        var elsewhere = await db.Subscriptions
            .FirstOrDefaultAsync(s => s.StoreReference == purchase.StoreReference && s.Source == request.Store && s.FamilyId != familyId, ct);
        if (elsewhere is not null)
        {
            if (elsewhere.PurchasedByUserId != userId || await IsParentOf(elsewhere.FamilyId, userId, ct))
            {
                throw new ConflictException("billing.purchase_in_use", "This purchase already unlocks Family Plus for another family.");
            }

            elsewhere.DetachStore(now);
        }

        // One free week per family and per parent: a parent who had it in another family does not get it again here.
        var trialUsedElsewhere = await db.Subscriptions.AnyAsync(s => s.TrialStartedByUserId == userId && s.FamilyId != familyId, ct) ||
                                 (await db.Subscriptions.AsNoTracking().Where(s => s.FamilyId == familyId).Select(s => s.TrialStartedByUserId).FirstOrDefaultAsync(ct) != userId &&
                                  await OfferGuard.UsedAsync(db, userId, OfferKind.Trial, ct));
        await updater.ApplyAsync(familyId, request.Store, purchase, userId, ct, trialAllowed: !trialUsedElsewhere);
        if (await db.Subscriptions.AnyAsync(s => s.FamilyId == familyId && s.TrialStartedByUserId == userId, ct))
        {
            await OfferGuard.RecordAsync(db, userId, OfferKind.Trial, now, ct);
            await db.SaveChangesAsync(ct);
        }
        return await Build(familyId, ct);
    }

    private Task<bool> IsParentOf(Guid familyId, Guid? userId, CancellationToken ct) =>
        userId is null ? Task.FromResult(false) : db.FamilyMembers.AnyAsync(m => m.FamilyId == familyId && m.UserId == userId && m.Role != FamilyRole.Caregiver, ct);

    private async Task<EntitlementDto> Build(Guid familyId, CancellationToken ct)
    {
        var userId = User.UserId();
        var e = await entitlements.GetAsync(familyId, userId, ct);
        var u = await entitlements.UsageAsync(familyId, ct);
        var sub = e.Subscription;
        var isParent = HttpContext.IsParent();
        var selling = !options.Value.FreeLaunch;

        // Whose plan this is: the parent who pays, or who started the trial.
        var holderId = sub?.Source switch
        {
            SubscriptionSource.Trial => sub.TrialStartedByUserId,
            SubscriptionSource.AppStore or SubscriptionSource.GooglePlay => sub.PurchasedByUserId,
            _ => null,
        };
        var holderName = holderId is null ? null : await db.Users.AsNoTracking().Where(x => x.Id == holderId).Select(x => x.DisplayName).FirstOrDefaultAsync(ct);
        var holderInFamily = await IsParentOf(familyId, holderId, ct);
        var covered = sub is not null && sub.IsRenewingStorePlan(clock.GetUtcNow(), options.Value.Grace) && holderInFamily;

        return new EntitlementDto(
            e.Plan.ToString(),
            e.State.ToString(),
            sub is null || sub.Source == SubscriptionSource.None ? null : sub.Source.ToString(),
            sub?.ProductId,
            sub?.ExpiresAt,
            sub?.WillRenew ?? false,
            e.TrialAvailable && isParent,
            sub?.PurchasedByUserId == userId,
            ToDto(e.Limits),
            new UsageDto(u.Adults, u.ScansThisWeek, u.ScansThisMonth, u.ActiveShareLinks, u.AssistantThisWeek, u.AlbumPhotos, u.VaultDocuments),
            selling,
            holderName,
            holderInFamily,
            selling && isParent && !covered,
            sub?.GiftUntil > clock.GetUtcNow() ? sub.GiftUntil : null,
            isParent ? StoreAccount.TokenFor(userId) : null);
    }

    private static PlanLimitsDto ToDto(PlanLimits l) => new(l.MaxAdults, l.ScansPerWeek, l.ScansPerMonth, l.ActiveShareLinks, l.RemindersPerItem,
        l.AssistantPerWeek, l.LockDaysPerWeek, l.BlockedApps, l.BlockedSites, l.AlbumPhotos, l.VaultDocuments, l.WeeklyReport, l.CalendarSync,
        l.StrictDeviceControl, l.NameIdeas, l.HealthPhotos); // the monthly cap (Plus) is not shown
}

/// <summary>Writes a verified store state onto the family's subscription and records the analytics events.</summary>
public class SubscriptionUpdater(HallyDbContext db, IAnalytics analytics, TimeProvider clock, ILogger<SubscriptionUpdater> logger)
{
    /// <param name="trialAllowed">False when the buying parent already had a free trial in another family.</param>
    public async Task ApplyAsync(Guid familyId, SubscriptionSource store, StorePurchase purchase, Guid? userId, CancellationToken ct, bool trialAllowed = true)
    {
        var sub = await db.Subscriptions.FirstOrDefaultAsync(s => s.FamilyId == familyId, ct);
        if (sub is null)
        {
            sub = new Subscription(familyId);
            db.Subscriptions.Add(sub);
        }

        var change = sub.ApplyStore(store, purchase.ProductId, purchase.StoreReference, purchase.ExpiresAt, purchase.WillRenew, userId, clock.GetUtcNow(),
            purchase.InTrial, trialAllowed);
        var props = new Dictionary<string, object?> { ["product"] = purchase.ProductId, ["store"] = store.ToString() };
        switch (change)
        {
            case SubscriptionChange.Started:
                analytics.Track(AnalyticsEvents.SubscriptionStarted, userId ?? sub.PurchasedByUserId, familyId, props);
                break;
            case SubscriptionChange.TrialStarted:
                analytics.Track(AnalyticsEvents.TrialStarted, userId, familyId, props);
                break;
            case SubscriptionChange.TrialDenied:
                logger.LogInformation("Store free trial refused: the family already used its trial");
                analytics.Track(AnalyticsEvents.TrialDenied, userId, familyId, props);
                break;
            case SubscriptionChange.Cancelled:
                analytics.Track(AnalyticsEvents.SubscriptionCancelled, sub.PurchasedByUserId, familyId, props);
                break;
        }

        await db.SaveChangesAsync(ct);
    }
}

/// <summary>Store server notifications. The payloads are only used to find which purchase changed;
/// its state is always re-read from the store API, so a forged notification can at most cause a re-check.</summary>
[ApiController]
[AllowAnonymous]
[Route("api/v1/billing/notifications")]
public class StoreNotificationsController(
    HallyDbContext db,
    StoreVerification verification,
    SubscriptionUpdater updater,
    IOptions<BillingOptions> options,
    ILogger<StoreNotificationsController> logger) : ControllerBase
{
    /// <summary>App Store Server Notifications V2: { "signedPayload": "..." }.</summary>
    [HttpPost("apple")]
    public async Task<IActionResult> Apple([FromBody] JsonElement body, CancellationToken ct)
    {
        string? originalTransactionId = null;
        var revoked = false;
        try
        {
            var payload = AppStoreVerifier.JwsPayload(body.GetProperty("signedPayload").GetString()!);
            revoked = payload.TryGetProperty("notificationType", out var type) && type.GetString() is "REFUND" or "REVOKE";
            var tx = AppStoreVerifier.JwsPayload(payload.GetProperty("data").GetProperty("signedTransactionInfo").GetString()!);
            originalTransactionId = tx.GetProperty("originalTransactionId").GetString();
        }
        catch (Exception ex) when (ex is FormatException or KeyNotFoundException or InvalidOperationException or JsonException or ArgumentException)
        {
            return BadRequest();
        }

        await Refresh(SubscriptionSource.AppStore, originalTransactionId, ct, revoked);
        return Ok();
    }

    /// <summary>Google Play real-time developer notifications via a Pub/Sub push subscription
    /// whose URL carries <c>?token=</c> (Billing:Google:NotificationToken).</summary>
    [HttpPost("google")]
    public async Task<IActionResult> Google([FromQuery] string? token, [FromBody] JsonElement body, CancellationToken ct)
    {
        var expected = options.Value.Google.NotificationToken;
        if (expected.Length == 0 || token is null ||
            !System.Security.Cryptography.CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(token), Encoding.UTF8.GetBytes(expected)))
        {
            return Unauthorized();
        }

        string? purchaseToken = null;
        var voidedPurchase = false;
        try
        {
            var data = Convert.FromBase64String(body.GetProperty("message").GetProperty("data").GetString()!);
            using var doc = JsonDocument.Parse(data);
            if (doc.RootElement.TryGetProperty("subscriptionNotification", out var n))
            {
                purchaseToken = n.GetProperty("purchaseToken").GetString();
            }
            else if (doc.RootElement.TryGetProperty("voidedPurchaseNotification", out var voided))
            {
                // Refunded or charged back: Play revokes the subscription, and the re-check below ends Plus.
                purchaseToken = voided.GetProperty("purchaseToken").GetString();
                voidedPurchase = true;
                logger.LogInformation("Google Play voided purchase notification");
            }
        }
        catch (Exception ex) when (ex is FormatException or KeyNotFoundException or InvalidOperationException or JsonException)
        {
            return BadRequest();
        }

        await Refresh(SubscriptionSource.GooglePlay, purchaseToken, ct, voidedPurchase);
        return Ok(); // ack so Pub/Sub does not redeliver
    }

    /// <param name="refunded">The store said the purchase was refunded or revoked. When the store API no longer
    /// knows it, Plus ends now instead of running to the paid-up date.</param>
    private async Task Refresh(SubscriptionSource store, string? reference, CancellationToken ct, bool refunded = false)
    {
        if (string.IsNullOrEmpty(reference))
        {
            return;
        }

        var sub = await db.Subscriptions.AsNoTracking().FirstOrDefaultAsync(s => s.Source == store && s.StoreReference == reference, ct);
        if (sub is null)
        {
            logger.LogInformation("Store notification for an unknown {Store} purchase", store);
            return;
        }

        var purchase = await verification.VerifyAsync(store, reference, ct);
        if (purchase is null)
        {
            if (refunded && sub.ProductId is { } productId)
            {
                await updater.ApplyAsync(sub.FamilyId, store, new StorePurchase(productId, reference, DateTimeOffset.UnixEpoch, false), null, ct);
            }

            return;
        }

        await updater.ApplyAsync(sub.FamilyId, store, purchase, null, ct);
    }
}
