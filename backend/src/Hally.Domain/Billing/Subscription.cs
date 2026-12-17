using Hally.Domain.Common;

namespace Hally.Domain.Billing;

public enum Plan
{
    Free,
    Plus,
}

/// <summary>Where the current entitlement came from.</summary>
public enum SubscriptionSource
{
    None,
    Trial,
    AppStore,
    GooglePlay,
}

/// <summary>What the client sees. Computed from the stored dates, never stored.</summary>
public enum SubscriptionState
{
    Free,
    Trialing,
    Active,
    GracePeriod,
    Expired,

    /// <summary>The store gave a free trial, but this family (or this parent in another family) already had one.
    /// No Plus until the first paid period starts.</summary>
    TrialDenied,

    /// <summary>Plus as a gift (an invited family joined): nothing paid, nothing renews.</summary>
    Gift,
}

/// <summary>The family's Family Plus entitlement. One row per family; it is kept after expiry so that the
/// free trial cannot be started twice. Store purchases are only ever written from a server-side verification,
/// never from what the client says it bought.</summary>
public class Subscription : Entity
{
    public static readonly TimeSpan DefaultTrialLength = TimeSpan.FromDays(7);

    private Subscription() { }

    public Subscription(Guid familyId)
    {
        FamilyId = familyId;
    }

    public Guid FamilyId { get; private set; }
    public SubscriptionSource Source { get; private set; }
    public string? ProductId { get; private set; }

    /// <summary>Apple originalTransactionId or Google purchase token: the key used to re-check the purchase.</summary>
    public string? StoreReference { get; private set; }

    public Guid? PurchasedByUserId { get; private set; }
    public DateTimeOffset? StartedAt { get; private set; }
    public DateTimeOffset? ExpiresAt { get; private set; }
    public bool WillRenew { get; private set; }
    public DateTimeOffset? CancelledAt { get; private set; }
    public DateTimeOffset? TrialStartedAt { get; private set; }
    public Guid? TrialStartedByUserId { get; private set; }
    public DateTimeOffset? LastVerifiedAt { get; private set; }

    /// <summary>The store's current period is its free-trial offer (7 days free, then the chosen package renews).</summary>
    public bool InStoreTrial { get; private set; }

    /// <summary>The store trial was refused by Hally because the family already used its trial.</summary>
    public bool TrialWithheld { get; private set; }

    /// <summary>The store purchase whose free trial counted as this family's trial.</summary>
    public string? TrialStoreReference { get; private set; }
    public DateTimeOffset UpdatedAt { get; private set; } = DateTimeOffset.UtcNow;

    /// <summary>Gifted Plus (referrals) lasts until here, whatever the store says. Gifts add up.</summary>
    public DateTimeOffset? GiftUntil { get; private set; }

    public bool TrialUsed => TrialStartedAt is not null;

    /// <summary>Adds gifted Plus days: from now, or from the end of an earlier gift that still runs.</summary>
    public void AddGift(TimeSpan length, DateTimeOffset now)
    {
        GiftUntil = (GiftUntil is { } until && until > now ? until : now) + length;
        UpdatedAt = now;
    }

    public SubscriptionState StateAt(DateTimeOffset now, TimeSpan grace)
    {
        var state = StoreStateAt(now, grace);
        return state is SubscriptionState.Free or SubscriptionState.Expired or SubscriptionState.TrialDenied && GiftUntil > now
            ? SubscriptionState.Gift
            : state;
    }

    private SubscriptionState StoreStateAt(DateTimeOffset now, TimeSpan grace)
    {
        if (Source == SubscriptionSource.None || ExpiresAt is null)
        {
            return SubscriptionState.Free;
        }

        if (InStoreTrial && TrialWithheld)
        {
            // A second free trial for the same family: the store does not charge yet, so Hally does not unlock yet.
            return ExpiresAt > now ? SubscriptionState.TrialDenied : SubscriptionState.Expired;
        }

        if (ExpiresAt > now)
        {
            return Source == SubscriptionSource.Trial || InStoreTrial ? SubscriptionState.Trialing : SubscriptionState.Active;
        }

        // Stores retry failed renewals for a few days; keep Plus during that window so a card hiccup
        // does not lock a family out mid-week.
        if (Source != SubscriptionSource.Trial && WillRenew && ExpiresAt + grace > now)
        {
            return SubscriptionState.GracePeriod;
        }

        return SubscriptionState.Expired;
    }

    public Plan PlanAt(DateTimeOffset now, TimeSpan grace) => StateAt(now, grace) switch
    {
        SubscriptionState.Trialing or SubscriptionState.Active or SubscriptionState.GracePeriod or SubscriptionState.Gift => Plan.Plus,
        _ => Plan.Free,
    };

    public void StartTrial(Guid userId, DateTimeOffset now, TimeSpan? length = null)
    {
        if (TrialUsed)
        {
            throw new DomainException("billing.trial_used", "This family already used its free trial.");
        }

        if (Source is SubscriptionSource.AppStore or SubscriptionSource.GooglePlay && ExpiresAt > now)
        {
            throw new DomainException("billing.already_subscribed", "This family already has Family Plus.");
        }

        Source = SubscriptionSource.Trial;
        ProductId = null;
        StoreReference = null;
        TrialStartedAt = now;
        TrialStartedByUserId = userId;
        StartedAt = now;
        ExpiresAt = now + (length ?? DefaultTrialLength);
        WillRenew = false;
        CancelledAt = null;
        UpdatedAt = now;
    }

    /// <summary>Applies a store's answer. Returns what changed so the caller can record analytics.
    /// <paramref name="inTrial"/>: the store says this period is its free trial. A family gets one free trial: a
    /// store trial for a family that already had one (or started by a parent who had one in another family,
    /// <paramref name="trialAllowed"/> false) is accepted as a purchase but gives no Plus until the first paid period.</summary>
    public SubscriptionChange ApplyStore(SubscriptionSource store, string productId, string storeReference, DateTimeOffset expiresAt,
        bool willRenew, Guid? purchasedBy, DateTimeOffset now, bool inTrial = false, bool trialAllowed = true)
    {
        if (store is not (SubscriptionSource.AppStore or SubscriptionSource.GooglePlay))
        {
            throw new ArgumentOutOfRangeException(nameof(store));
        }

        var wasPaid = Source == store && StoreReference == storeReference && ExpiresAt > now && !(InStoreTrial && TrialWithheld);
        var wasRenewing = WillRenew;
        var trialStarted = false;
        var trialDenied = false;
        if (inTrial)
        {
            if (TrialStoreReference == storeReference)
            {
                TrialWithheld = false; // the trial this family already counted
            }
            else if (!TrialUsed && trialAllowed)
            {
                TrialStartedAt = now;
                TrialStartedByUserId = purchasedBy;
                TrialStoreReference = storeReference;
                TrialWithheld = false;
                trialStarted = true;
            }
            else
            {
                trialDenied = !(StoreReference == storeReference && TrialWithheld);
                TrialWithheld = true;
            }
        }
        else
        {
            TrialWithheld = false;
        }

        InStoreTrial = inTrial;

        Source = store;
        ProductId = productId;
        StoreReference = storeReference;
        PurchasedByUserId = purchasedBy ?? PurchasedByUserId;
        StartedAt = wasPaid ? StartedAt : now;
        ExpiresAt = expiresAt;
        WillRenew = willRenew;
        LastVerifiedAt = now;
        UpdatedAt = now;

        if (!willRenew && wasRenewing)
        {
            CancelledAt = now;
            return SubscriptionChange.Cancelled;
        }

        if (willRenew)
        {
            CancelledAt = null;
        }

        if (trialStarted)
        {
            return SubscriptionChange.TrialStarted;
        }

        if (trialDenied)
        {
            return SubscriptionChange.TrialDenied;
        }

        if (InStoreTrial && TrialWithheld)
        {
            return SubscriptionChange.None; // still waiting for the first paid period
        }

        return wasPaid ? SubscriptionChange.Renewed : expiresAt > now ? SubscriptionChange.Started : SubscriptionChange.None;
    }

    /// <summary>The payer moved their store purchase to another family (they left this one). This family drops back to
    /// Free; the trial history stays so the trial still cannot be started twice.</summary>
    public void DetachStore(DateTimeOffset now)
    {
        if (Source is not (SubscriptionSource.AppStore or SubscriptionSource.GooglePlay))
        {
            return;
        }

        Source = SubscriptionSource.None;
        ProductId = null;
        StoreReference = null;
        PurchasedByUserId = null;
        StartedAt = null;
        ExpiresAt = null;
        WillRenew = false;
        InStoreTrial = false;
        TrialWithheld = false;
        CancelledAt = now;
        UpdatedAt = now;
    }

    /// <summary>A store subscription that is paid up and will renew: buying a second one for the same family would only
    /// charge a second parent for nothing.</summary>
    public bool IsRenewingStorePlan(DateTimeOffset now, TimeSpan grace) =>
        Source is SubscriptionSource.AppStore or SubscriptionSource.GooglePlay && WillRenew &&
        StoreStateAt(now, grace) is SubscriptionState.Active or SubscriptionState.GracePeriod or SubscriptionState.Trialing or SubscriptionState.TrialDenied;
}

public enum SubscriptionChange
{
    None,
    Started,
    Renewed,
    Cancelled,
    TrialStarted,
    TrialDenied,
}

/// <summary>What a plan allows. Values come from configuration (Billing:Free / Billing:Plus) so they can change without a release.
/// A number at or below zero means "no limit"; a flag set to false means the feature needs Plus.</summary>
public record PlanLimits(int MaxAdults, int ScansPerWeek, int ScansPerMonth, int ActiveShareLinks, int RemindersPerItem)
{
    /// <summary>Messages to Hally (typed or spoken) per week, for the whole family.</summary>
    public int AssistantPerWeek { get; init; }

    /// <summary>Hidden abuse cap on messages to Hally per calendar month, for the whole family (Plus: 1,000). Not shown
    /// in the app; reaching it is not an upsell, Hally simply reopens on the 1st.</summary>
    public int AssistantPerMonth { get; init; }

    /// <summary>After this many messages in a month (Plus: 300) the app shows a calm "you used Hally a lot" note once.
    /// Nothing stops: no extra charge, no ads.</summary>
    public int AssistantNoticePerMonth { get; init; }

    /// <summary>Days per week the "Süren doldu" lock may close a child's device (per child). Counting and the
    /// notification keep working on the other days.</summary>
    public int LockDaysPerWeek { get; init; }

    /// <summary>Apps a parent can block on one child's devices.</summary>
    public int BlockedApps { get; init; }

    /// <summary>Sites a parent can block for one child (the harmful-site filter is always on and not counted).</summary>
    public int BlockedSites { get; init; }

    public int AlbumPhotos { get; init; }

    public int VaultDocuments { get; init; }

    /// <summary>Weekly family report (screen and push).</summary>
    public bool WeeklyReport { get; init; } = true;

    /// <summary>Phone calendars (Google, iCloud, Outlook) into Hally and the iCal link out.</summary>
    public bool CalendarSync { get; init; } = true;

    /// <summary>New apps stay closed until a parent decides, and "allow-only" site mode.</summary>
    public bool StrictDeviceControl { get; init; } = true;

    /// <summary>"Benzer isimler": names like the ones you liked, from the AI service (İsim bulalım).</summary>
    public bool NameIdeas { get; init; } = true;

    /// <summary>Reading a vaccine card or test results from a photo (AI service).</summary>
    public bool HealthPhotos { get; init; } = true;

    public static bool Allows(int limit, int used) => limit <= 0 || used < limit;
}
