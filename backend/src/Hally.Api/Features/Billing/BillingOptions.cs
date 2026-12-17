using Hally.Domain.Billing;

namespace Hally.Api.Features.Billing;

/// <summary>Plans, store products and store credentials. Limits and products are configuration so pricing
/// and packaging can change without an app release. Prices themselves always come from the stores.</summary>
public class BillingOptions
{
    public const string Section = "Billing";

    /// <summary>Days of Plus kept after a store renewal fails while the store is still retrying.</summary>
    public int GraceDays { get; set; } = 3;

    public int TrialDays { get; set; } = 7;

    /// <summary>"Arkadaş aileni davet et": gifted Plus days for both families when an invited family uses the code.</summary>
    public int ReferralDays { get; set; } = 30;

    /// <summary>The inviting family is gifted at most this many times in 365 days (the invited family always is).</summary>
    public int ReferralMaxPerYear { get; set; } = 12;

    /// <summary>A family can type an invite code only in its first days (it is meant for new families).</summary>
    public int ReferralWindowDays { get; set; } = 14;

    /// <summary>Free launch: nothing is sold yet. Every family gets the <see cref="Plus"/> limits (they still cap AI
    /// cost), no trial is offered and the app hides the plan card and paywall. Turn off once in-app purchases are
    /// wired up in the app; App Review rejects a paywall that cannot complete a purchase.</summary>
    public bool FreeLaunch { get; set; }

    /// <summary>Decided 2026-12-03: safety (SOS, check-in, medication, location), calendar, tasks, messages and any
    /// number of children and relatives stay free; the smart and convenience parts are limited.</summary>
    public PlanLimitOptions Free { get; set; } = new()
    {
        MaxAdults = 2,
        ScansPerWeek = 3,
        ScansPerMonth = 0,
        ActiveShareLinks = 3,
        RemindersPerItem = 1,
        AssistantPerWeek = 15,
        LockDaysPerWeek = 5,
        BlockedApps = 5,
        BlockedSites = 5,
        AlbumPhotos = 50,
        VaultDocuments = 5,
        WeeklyReport = false,
        CalendarSync = false,
        StrictDeviceControl = false,
        NameIdeas = false,
        HealthPhotos = false,
    };

    /// <summary>Decided 2026-12-11: after 300 messages a month the family sees a calm note and keeps going (no extra
    /// charge, no ads); a hidden cap of 1,000 stops abuse (at gpt-6-luna prices 1,000 messages stay within a yearly
    /// family's net contribution).</summary>
    public PlanLimitOptions Plus { get; set; } = new()
    {
        MaxAdults = 6,
        ScansPerWeek = 0,
        ScansPerMonth = 100,
        ActiveShareLinks = 0,
        RemindersPerItem = 5,
        AssistantNoticePerMonth = 300,
        AssistantPerMonth = 1000,
    };

    /// <summary>Store product ids. Empty = <see cref="DefaultProducts"/>.</summary>
    public List<ProductOptions> Products { get; set; } = [];

    /// <summary>Accepts "sandbox:..." purchase tokens without a store. Honoured only in Development and Testing.</summary>
    public bool SandboxPurchases { get; set; }

    /// <summary>Launch price with a real end date (decided 2026-12-11). Off while <see cref="CampaignOptions.EndsAt"/> is empty.</summary>
    public CampaignOptions Campaign { get; set; } = new();

    public AppleStoreOptions Apple { get; set; } = new();

    public GooglePlayOptions Google { get; set; } = new();

    public IReadOnlyList<ProductOptions> EffectiveProducts => Products.Count > 0 ? Products : DefaultProducts;

    public static readonly IReadOnlyList<ProductOptions> DefaultProducts =
    [
        // Shown only until the store answers with its own localized price (decided 2026-11-24).
        new() { Id = "hally_plus_monthly", Period = "monthly", FallbackPrices = new() { ["TRY"] = "₺99,99" } },
        new() { Id = "hally_plus_yearly", Period = "yearly", FallbackPrices = new() { ["TRY"] = "₺999,99" } },
    ];

    public TimeSpan Grace => TimeSpan.FromDays(Math.Max(0, GraceDays));

    public PlanLimits LimitsFor(Plan plan)
    {
        var o = plan == Plan.Plus || FreeLaunch ? Plus : Free;
        return new PlanLimits(o.MaxAdults, o.ScansPerWeek, o.ScansPerMonth, o.ActiveShareLinks, o.RemindersPerItem)
        {
            AssistantPerWeek = o.AssistantPerWeek,
            AssistantPerMonth = o.AssistantPerMonth,
            AssistantNoticePerMonth = o.AssistantNoticePerMonth,
            LockDaysPerWeek = o.LockDaysPerWeek,
            BlockedApps = o.BlockedApps,
            BlockedSites = o.BlockedSites,
            AlbumPhotos = o.AlbumPhotos,
            VaultDocuments = o.VaultDocuments,
            WeeklyReport = o.WeeklyReport,
            CalendarSync = o.CalendarSync,
            StrictDeviceControl = o.StrictDeviceControl,
            NameIdeas = o.NameIdeas,
            HealthPhotos = o.HealthPhotos,
        };
    }
}

public class PlanLimitOptions
{
    public int MaxAdults { get; set; }
    public int ScansPerWeek { get; set; }
    public int ScansPerMonth { get; set; }
    public int ActiveShareLinks { get; set; }
    public int RemindersPerItem { get; set; }
    public int AssistantPerWeek { get; set; }
    public int AssistantPerMonth { get; set; }
    public int AssistantNoticePerMonth { get; set; }
    public int LockDaysPerWeek { get; set; }
    public int BlockedApps { get; set; }
    public int BlockedSites { get; set; }
    public int AlbumPhotos { get; set; }
    public int VaultDocuments { get; set; }
    public bool WeeklyReport { get; set; } = true;
    public bool CalendarSync { get; set; } = true;
    public bool StrictDeviceControl { get; set; } = true;
    public bool NameIdeas { get; set; } = true;
    public bool HealthPhotos { get; set; } = true;
}

public class ProductOptions
{
    /// <summary>Same id in App Store Connect and Google Play Console.</summary>
    public string Id { get; set; } = string.Empty;

    /// <summary>monthly | yearly</summary>
    public string Period { get; set; } = "monthly";

    /// <summary>Optional display prices used only until the store SDK returns the localized price,
    /// e.g. { "TRY": "₺139,99", "USD": "$7.99" }. Not a source of truth.</summary>
    public Dictionary<string, string> FallbackPrices { get; set; } = [];
}

/// <summary>"Lansman fiyatı": the store price of <see cref="ProductId"/> is lowered until <see cref="EndsAt"/> and raised
/// afterwards; families who subscribed keep the lower price (Play legacy price cohort / App Store "keep current price").
/// The app counts down to this one date for everyone and hides the campaign once it passes; the timer never restarts.</summary>
public class CampaignOptions
{
    /// <summary>When the launch price ends (UTC or with offset, e.g. 2027-01-31T23:59:59+03:00). Empty = no campaign.</summary>
    public DateTimeOffset? EndsAt { get; set; }

    public string ProductId { get; set; } = "hally_plus_yearly";

    /// <summary>Display price during the campaign until the store answers (the store price itself is set in the consoles).</summary>
    public Dictionary<string, string> LaunchPrices { get; set; } = new() { ["TRY"] = "₺799,99" };

    /// <summary>The price after <see cref="EndsAt"/>, shown as "1 Şubat'tan sonra ₺999,99".</summary>
    public Dictionary<string, string> PricesAfter { get; set; } = new() { ["TRY"] = "₺999,99" };

    public bool IsActive(DateTimeOffset now, bool freeLaunch) => !freeLaunch && EndsAt is { } end && end > now && ProductId.Length > 0;
}

public class AppleStoreOptions
{
    public string BundleId { get; set; } = string.Empty;
    public string IssuerId { get; set; } = string.Empty;
    public string KeyId { get; set; } = string.Empty;

    /// <summary>App Store Connect API .p8 key (PEM). Secret: environment only.</summary>
    public string PrivateKey { get; set; } = string.Empty;

    /// <summary>Production | Sandbox</summary>
    public string Environment { get; set; } = "Production";

    public bool IsConfigured => BundleId.Length > 0 && IssuerId.Length > 0 && KeyId.Length > 0 && PrivateKey.Length > 0;
}

public class GooglePlayOptions
{
    public string PackageName { get; set; } = string.Empty;

    /// <summary>Service account JSON with Android Publisher access. Secret: environment only.</summary>
    public string ServiceAccountJson { get; set; } = string.Empty;

    /// <summary>Shared secret in the Pub/Sub push URL (?token=...). Secret: environment only.</summary>
    public string NotificationToken { get; set; } = string.Empty;

    public bool IsConfigured => PackageName.Length > 0 && ServiceAccountJson.Length > 0;
}
