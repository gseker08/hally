using Hally.Domain.Common;

namespace Hally.Domain.ChildMode;

/// <summary>A child's own phone, paired with a one-time code from a parent's phone. There is no account, email or
/// password: the device holds a random token (only its hash is stored) that a parent can revoke at any time.</summary>
public class ChildDevice : Entity
{
    private ChildDevice() { }

    public ChildDevice(Guid familyId, Guid childId, string tokenHash, string? name, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        TokenHash = tokenHash;
        Name = string.IsNullOrWhiteSpace(name) ? null : name.Trim()[..Math.Min(name.Trim().Length, 60)];
        CreatedAt = now;
        LastSeenAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public string TokenHash { get; private set; } = default!;
    public string? Name { get; private set; }
    public DateTimeOffset LastSeenAt { get; private set; }
    public DateTimeOffset? RevokedAt { get; private set; }

    public bool IsActive => RevokedAt is null;

    public void Seen(DateTimeOffset now) => LastSeenAt = now;

    public void Revoke(DateTimeOffset now)
    {
        RevokedAt ??= now;
        PushToken = null;
        VoipToken = null;
    }

    /// <summary>"android" or "ios", from the app's X-Hally-Platform header (null: an app from before it was sent).
    /// The lock, app and site controls only work on Android, so parents see a note for an iPad or iPhone.</summary>
    public string? Platform { get; private set; }

    /// <summary>Keeps a known platform; true when it changed.</summary>
    public bool SetPlatform(string? platform)
    {
        var p = platform?.Trim().ToLowerInvariant();
        if (p is not ("android" or "ios") || p == Platform)
        {
            return false;
        }

        Platform = p;
        return true;
    }

    /// <summary>FCM token of the child's phone, so a parent's call can ring it.</summary>
    public string? PushToken { get; private set; }

    public void SetPushToken(string? token) => PushToken = string.IsNullOrWhiteSpace(token) ? null : token.Trim();

    /// <summary>iPhone only: PushKit VoIP token, so a parent's call rings with CallKit even when the app is closed.</summary>
    public string? VoipToken { get; private set; }

    public void SetVoipToken(string? token) =>
        VoipToken = string.IsNullOrWhiteSpace(token) || token.Trim().Length > 200 ? null : token.Trim();

    /// <summary>Wrong exit PINs in a row before the phone has to wait.</summary>
    public const int MaxExitTries = 5;

    public static readonly TimeSpan ExitWait = TimeSpan.FromMinutes(15);

    public int ExitFailures { get; private set; }
    public DateTimeOffset? ExitBlockedUntil { get; private set; }

    public bool ExitBlocked(DateTimeOffset now) => ExitBlockedUntil > now;

    /// <summary>Counts a wrong PIN; the fifth in a row blocks tries for <see cref="ExitWait"/>. Returns the tries left.</summary>
    public int ExitFailed(DateTimeOffset now)
    {
        if (ExitBlockedUntil is { } until && until <= now)
        {
            ExitFailures = 0;
            ExitBlockedUntil = null;
        }

        ExitFailures++;
        if (ExitFailures < MaxExitTries)
        {
            return MaxExitTries - ExitFailures;
        }

        ExitBlockedUntil = now + ExitWait;
        return 0;
    }
}

/// <summary>A short-lived six-digit code a parent shows to pair a child's phone. Only the hash is kept; it works once.</summary>
public class PairingCode : Entity
{
    public static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(10);

    private PairingCode() { }

    public PairingCode(Guid familyId, Guid childId, Guid createdByUserId, string codeHash, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        CreatedByUserId = createdByUserId;
        CodeHash = codeHash;
        CreatedAt = now;
        ExpiresAt = now + Lifetime;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public Guid CreatedByUserId { get; private set; }
    public string CodeHash { get; private set; } = default!;
    public DateTimeOffset ExpiresAt { get; private set; }
    public DateTimeOffset? UsedAt { get; private set; }

    public bool IsUsable(DateTimeOffset now) => UsedAt is null && ExpiresAt > now;

    public void Use(DateTimeOffset now) => UsedAt = now;
}

public enum ClaimKind
{
    Chore,
    Habit,

    /// <summary>A screen-free idea from "Şimdi ne yapsam?" (built-in or the family's own).</summary>
    Activity,

    /// <summary>"Çalıştım" for an upcoming exam (item = the exam), once a day.</summary>
    Study,

    /// <summary>"Çantam hazır" for tomorrow's school bag (item = the child, once a day).</summary>
    Bag,
}

public enum ClaimStatus
{
    Pending,
    Approved,
    Rejected,
}

/// <summary>"Yaptım!": a child marked a chore or habit done on their own phone. With approval on, a parent confirms it
/// and only then the cherries land in the jar.</summary>
public class ChildClaim : Entity
{
    private ChildClaim() { }

    public ChildClaim(Guid familyId, Guid childId, ClaimKind kind, Guid itemId, string title, int points, DateOnly day, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        Kind = kind;
        ItemId = itemId;
        Title = title;
        Points = points;
        Day = day;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public ClaimKind Kind { get; private set; }

    /// <summary>The chore, habit or screen-free idea.</summary>
    public Guid ItemId { get; private set; }

    public string Title { get; private set; } = default!;
    public int Points { get; private set; }
    public DateOnly Day { get; private set; }
    public ClaimStatus Status { get; private set; }
    public DateTimeOffset? DecidedAt { get; private set; }
    public Guid? DecidedByUserId { get; private set; }

    public void Decide(bool approve, Guid? byUserId, DateTimeOffset now)
    {
        if (Status != ClaimStatus.Pending)
        {
            throw new DomainException("claim.decided", "This was already answered.");
        }

        Status = approve ? ClaimStatus.Approved : ClaimStatus.Rejected;
        DecidedAt = now;
        DecidedByUserId = byUserId;
    }
}

/// <summary>Screen time the child's own phone measured for one family-local day (seconds). The phone reports its running
/// total; the stored value only grows, so a late or repeated report never lowers it.</summary>
public class ScreenUsage : Entity
{
    private ScreenUsage() { }

    public ScreenUsage(Guid familyId, Guid childId, DateOnly day, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        Day = day;
        CreatedAt = now;
        UpdatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public DateOnly Day { get; private set; }
    public int Seconds { get; private set; }
    public DateTimeOffset UpdatedAt { get; private set; }

    /// <summary>When the "Süren doldu" lock first closed the device this day. The free plan counts these days.</summary>
    public DateTimeOffset? LockedAt { get; private set; }

    public void Report(int seconds, DateTimeOffset now)
    {
        Seconds = Math.Max(Seconds, Math.Clamp(seconds, 0, 24 * 3600));
        UpdatedAt = now;
    }

    /// <summary>Returns true the first time this day.</summary>
    public bool MarkLocked(DateTimeOffset now)
    {
        if (LockedAt is not null)
        {
            return false;
        }

        LockedAt = now;
        return true;
    }
}

public enum BonusSource
{
    Parent,
    Reward,
    /// <summary>Covers time already used past the limit when extra time is given, so the child gets all of it.</summary>
    CatchUp,
}

/// <summary>Extra screen minutes for one day: given by a parent or bought with cherries.</summary>
public class ScreenBonus : Entity
{
    public const int MaxMinutes = 240;

    private ScreenBonus() { }

    public ScreenBonus(Guid familyId, Guid childId, DateOnly day, int minutes, BonusSource source, Guid? byUserId, DateTimeOffset now)
    {
        if (minutes is < 1 or > MaxMinutes)
        {
            throw new DomainException("screen_bonus.minutes_invalid", $"Extra time must be 1-{MaxMinutes} minutes.");
        }

        FamilyId = familyId;
        ChildId = childId;
        Day = day;
        Minutes = minutes;
        Source = source;
        ByUserId = byUserId;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public DateOnly Day { get; private set; }
    public int Minutes { get; private set; }
    public BonusSource Source { get; private set; }
    public Guid? ByUserId { get; private set; }
}

/// <summary>A one-time extra-time code a parent made for a device without internet. It gives nothing by itself: the device
/// reports it when it is online again, and then it becomes a <see cref="ScreenBonus"/>.</summary>
public class ScreenCode : Entity
{
    private ScreenCode() { }

    public ScreenCode(Guid familyId, Guid childId, DateOnly day, int serial, int minutes, string code, Guid? byUserId, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        Day = day;
        Serial = serial;
        Minutes = minutes;
        Code = code;
        ByUserId = byUserId;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public DateOnly Day { get; private set; }

    /// <summary>The day's how-manieth code for this child (from 0); part of what the code is computed from.</summary>
    public int Serial { get; private set; }
    public int Minutes { get; private set; }
    public string Code { get; private set; } = string.Empty;
    public Guid? ByUserId { get; private set; }
    public DateTimeOffset? RedeemedAt { get; private set; }
}

/// <summary>The cherry streak: days in a row (up to today) with at least one done chore or habit.</summary>
public static class CherryStreak
{
    public const int BonusEvery = 7;
    public const int BonusCherries = 5;

    public static int Length(IReadOnlySet<DateOnly> activeDays, DateOnly today)
    {
        // Today without anything yet doesn't break a streak that ran until yesterday.
        var day = activeDays.Contains(today) ? today : today.AddDays(-1);
        var n = 0;
        while (activeDays.Contains(day))
        {
            n++;
            day = day.AddDays(-1);
        }

        return n;
    }
}
