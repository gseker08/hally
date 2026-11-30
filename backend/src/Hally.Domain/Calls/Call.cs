using Hally.Domain.Common;

namespace Hally.Domain.Calls;

public enum CallKind
{
    /// <summary>One person calls one person.</summary>
    Direct = 1,

    /// <summary>"Aile görüşmesi": a parent starts it, the family is invited, whoever wants joins.</summary>
    Family = 2,
}

public enum CallStatus
{
    Ringing = 1,
    Active = 2,
    Ended = 3,
    Missed = 4,
    Declined = 5,
}

/// <summary>Who is in a call. Adults are users (<c>u:</c>), a child is reached on the phone paired in child mode (<c>c:</c>).
/// The same string is the participant identity in the LiveKit room.</summary>
public static class CallIdentity
{
    public static string Adult(Guid userId) => $"u:{userId:N}";

    public static string Child(Guid childId) => $"c:{childId:N}";

    public static bool TryParse(string? identity, out bool isChild, out Guid id)
    {
        isChild = false;
        id = Guid.Empty;
        if (identity is not { Length: > 2 } || identity[1] != ':' || identity[0] is not ('u' or 'c'))
        {
            return false;
        }

        isChild = identity[0] == 'c';
        return Guid.TryParseExact(identity[2..], "N", out id);
    }
}

/// <summary>
/// A voice or video call inside a family. The media goes through the family's own LiveKit server; this record only
/// keeps who called whom, who is in the call and how it ended (for the call cards in chats and missed-call
/// notifications). Calls are never recorded.
/// </summary>
public class Call : Entity
{
    /// <summary>A call nobody answers stops ringing after this and counts as missed.</summary>
    public static readonly TimeSpan RingFor = TimeSpan.FromSeconds(45);

    /// <summary>Safety net when every app vanished without hanging up and the media server did not report it.</summary>
    public static readonly TimeSpan MaxLength = TimeSpan.FromHours(4);

    public const int MaxParticipants = 8;

    /// <summary>Call history (who called whom, when, how long) is kept for this many days, then deleted.</summary>
    public const int RetentionDays = 90;

    private Call() { }

    public Call(Guid familyId, CallKind kind, bool video, string caller, string? callee, IEnumerable<string> invited, DateTimeOffset now)
    {
        var list = invited.Where(i => i != caller).Distinct().ToList();
        if (list.Count == 0)
        {
            throw new DomainException("call.nobody_to_call", "There is nobody to call.");
        }

        if (kind == CallKind.Direct && (callee is null || list.Count != 1 || list[0] != callee))
        {
            throw new DomainException("call.invalid", "A direct call has exactly one person to call.");
        }

        FamilyId = familyId;
        Kind = kind;
        Video = video;
        CallerIdentity = caller;
        CalleeIdentity = kind == CallKind.Direct ? callee : null;
        Invited = list;
        InCall = [caller];
        Status = CallStatus.Ringing;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public CallKind Kind { get; private set; }
    public bool Video { get; private set; }
    public string CallerIdentity { get; private set; } = default!;

    /// <summary>Direct calls only.</summary>
    public string? CalleeIdentity { get; private set; }

    /// <summary>Everyone the call rang (not the caller).</summary>
    public List<string> Invited { get; private set; } = [];

    /// <summary>Who is in the room right now.</summary>
    public List<string> InCall { get; private set; } = [];

    public List<string> Declined { get; private set; } = [];
    public CallStatus Status { get; private set; }
    public DateTimeOffset? AnsweredAt { get; private set; }
    public DateTimeOffset? EndedAt { get; private set; }

    public string RoomName => $"hally-{Id:N}";

    public bool IsOpen => Status is CallStatus.Ringing or CallStatus.Active;

    public bool Involves(string identity) => CallerIdentity == identity || Invited.Contains(identity);

    public int? DurationSeconds => AnsweredAt is { } a && EndedAt is { } e ? (int)Math.Max(0, (e - a).TotalSeconds) : null;

    public void Accept(string identity, DateTimeOffset now)
    {
        if (!Involves(identity))
        {
            throw new DomainException("call.not_invited", "You are not in this call.");
        }

        if (!IsOpen)
        {
            throw new DomainException("call.over", "The call has ended.");
        }

        if (InCall.Contains(identity))
        {
            return;
        }

        if (InCall.Count >= MaxParticipants)
        {
            throw new DomainException("call.full", $"A call can have up to {MaxParticipants} people.");
        }

        InCall = [.. InCall, identity];
        Declined = Declined.Where(d => d != identity).ToList();
        if (Status == CallStatus.Ringing && identity != CallerIdentity)
        {
            Status = CallStatus.Active;
            AnsweredAt = now;
        }
    }

    /// <summary>A direct call ends when the callee declines; a family call when everyone invited declined.</summary>
    public void Decline(string identity, DateTimeOffset now)
    {
        if (!Involves(identity) || identity == CallerIdentity || !IsOpen || InCall.Contains(identity))
        {
            return;
        }

        if (!Declined.Contains(identity))
        {
            Declined = [.. Declined, identity];
        }

        if (Status == CallStatus.Ringing && Invited.All(Declined.Contains))
        {
            Close(CallStatus.Declined, now);
        }
    }

    /// <summary>Hanging up. A direct call ends for both; a family call ends when the last person leaves.</summary>
    public void Leave(string identity, DateTimeOffset now)
    {
        if (!IsOpen || !InCall.Contains(identity))
        {
            return;
        }

        InCall = InCall.Where(i => i != identity).ToList();
        if (Kind == CallKind.Direct || InCall.Count == 0 || (Status == CallStatus.Ringing && identity == CallerIdentity))
        {
            Finish(now);
        }
    }

    /// <summary>Ends an open call: missed when nobody answered, otherwise ended.</summary>
    public void Finish(DateTimeOffset now)
    {
        if (IsOpen)
        {
            Close(AnsweredAt is null ? CallStatus.Missed : CallStatus.Ended, now);
        }
    }

    /// <summary>Stops a call that rang too long or an open call nobody hung up. Returns whether it changed.</summary>
    public bool Expire(DateTimeOffset now)
    {
        if ((Status == CallStatus.Ringing && now - CreatedAt >= RingFor) || (Status == CallStatus.Active && now - (AnsweredAt ?? CreatedAt) >= MaxLength))
        {
            Finish(now);
            return true;
        }

        return false;
    }

    private void Close(CallStatus status, DateTimeOffset now)
    {
        Status = status;
        EndedAt = now;
        InCall = [];
    }
}
