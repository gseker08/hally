using Hally.Domain.Common;

namespace Hally.Domain.ChildMode;

/// <summary>What a parent decided for one app on a child's devices.</summary>
public enum AppRule
{
    /// <summary>Opens and counts as screen time.</summary>
    Allowed,

    /// <summary>Never opens: the lock page covers it.</summary>
    Blocked,

    /// <summary>Opens even when the time is up and doesn't count (homework, a dictionary).</summary>
    Free,
}

/// <summary>
/// An app installed on a child's paired phone or tablet, reported by the device's lock (only apps with a launcher
/// icon). Apps found at the first report are allowed; apps installed later wait blocked until a parent decides
/// (<see cref="Pending"/>).
/// </summary>
public class ChildApp : Entity
{
    public const int MaxPackageLength = 200;
    public const int MaxLabelLength = 80;

    /// <summary>Apps a parent named on an iPad or iPhone (Apple never tells Hally app names): "ios:{device}:{id}".</summary>
    public const string IosPrefix = "ios:";

    /// <summary>Named apps one iPad or iPhone may have.</summary>
    public const int MaxNamed = 15;

    public const int MaxNamedIdLength = 32;

    /// <summary>Apps one report may carry.</summary>
    public const int MaxPerReport = 400;

    private ChildApp() { }

    public ChildApp(Guid familyId, Guid childId, string package, string? label, bool firstReport, DateTimeOffset now)
    {
        package = package.Trim();
        if (package.Length is 0 or > MaxPackageLength)
        {
            throw new DomainException("app.package_invalid", "Invalid app.");
        }

        FamilyId = familyId;
        ChildId = childId;
        Package = package;
        Label = CleanLabel(label, package);
        Rule = firstReport ? AppRule.Allowed : AppRule.Blocked;
        Pending = !firstReport;
        CreatedAt = now;
        LastSeenAt = now;
    }

    public static string IosDevicePrefix(Guid deviceId) => $"{IosPrefix}{deviceId:N}:";

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public string Package { get; private set; } = default!;
    public string Label { get; private set; } = default!;
    public AppRule Rule { get; private set; }

    /// <summary>Installed after the first report and no parent decided yet (blocked until then).</summary>
    public bool Pending { get; private set; }

    public DateTimeOffset LastSeenAt { get; private set; }

    /// <summary>The family-local day of <see cref="TodaySeconds"/>.</summary>
    public DateOnly? Day { get; private set; }

    public int TodaySeconds { get; private set; }

    public void Seen(string? label, DateOnly day, int seconds, DateTimeOffset now)
    {
        Label = CleanLabel(label, Package);
        LastSeenAt = now;
        seconds = Math.Clamp(seconds, 0, 24 * 3600);
        TodaySeconds = Day == day ? Math.Max(TodaySeconds, seconds) : seconds;
        Day = day;
    }

    public void Decide(AppRule rule)
    {
        Rule = rule;
        Pending = false;
    }

    public int SecondsOn(DateOnly day) => Day == day ? TodaySeconds : 0;

    private static string CleanLabel(string? label, string package)
    {
        var l = string.IsNullOrWhiteSpace(label) ? package : label.Trim();
        return l.Length > MaxLabelLength ? l[..MaxLabelLength] : l;
    }
}
