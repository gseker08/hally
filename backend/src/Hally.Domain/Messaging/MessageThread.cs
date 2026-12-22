using Hally.Domain.Common;

namespace Hally.Domain.Messaging;

public enum MessageThreadKind
{
    /// <summary>One per family: every adult member reads and writes it.</summary>
    Family,

    /// <summary>Between exactly two adults of the same family.</summary>
    Direct,

    /// <summary>Between an adult (<see cref="MessageThread.UserA"/>) and a child's paired phone (<see cref="MessageThread.ChildId"/>).</summary>
    Child,

    /// <summary>Between two children's paired phones (<see cref="MessageThread.ChildId"/> and <see cref="MessageThread.ChildBId"/>).
    /// The parents can read it; nobody else.</summary>
    Sibling,

    /// <summary>One per family: every child with a paired phone ("Kardeşler"). The parents can read it.</summary>
    Siblings,
}

/// <summary>A conversation between the adults of a family. Created on first use.</summary>
public class MessageThread : Entity
{
    public const string FamilyKey = "family";

    private MessageThread() { }

    private MessageThread(Guid familyId, MessageThreadKind kind, string key, Guid? userA, Guid? userB, DateTimeOffset now)
    {
        FamilyId = familyId;
        Kind = kind;
        Key = key;
        UserA = userA;
        UserB = userB;
        CreatedAt = now;
    }

    public static MessageThread ForFamily(Guid familyId, DateTimeOffset now) =>
        new(familyId, MessageThreadKind.Family, FamilyKey, null, null, now);

    public static MessageThread Direct(Guid familyId, Guid one, Guid other, DateTimeOffset now)
    {
        if (one == other)
        {
            throw new DomainException("messages.self_chat", "A direct chat needs two different people.");
        }

        var (a, b) = one.CompareTo(other) < 0 ? (one, other) : (other, one);
        return new(familyId, MessageThreadKind.Direct, DirectKey(one, other), a, b, now);
    }

    public static MessageThread WithChild(Guid familyId, Guid userId, Guid childId, DateTimeOffset now) =>
        new(familyId, MessageThreadKind.Child, ChildKey(userId, childId), userId, null, now) { ChildId = childId };

    public const string SiblingsKey = "siblings";

    public static MessageThread BetweenSiblings(Guid familyId, Guid one, Guid other, DateTimeOffset now)
    {
        if (one == other)
        {
            throw new DomainException("messages.self_chat", "A sibling chat needs two different children.");
        }

        var (a, b) = one.CompareTo(other) < 0 ? (one, other) : (other, one);
        return new(familyId, MessageThreadKind.Sibling, SiblingKey(a, b), null, null, now) { ChildId = a, ChildBId = b };
    }

    public static MessageThread ForSiblings(Guid familyId, DateTimeOffset now) =>
        new(familyId, MessageThreadKind.Siblings, SiblingsKey, null, null, now);

    /// <summary>Stable key of the chat between two children, whatever the order.</summary>
    public static string SiblingKey(Guid one, Guid other)
    {
        var (a, b) = one.CompareTo(other) < 0 ? (one, other) : (other, one);
        return $"s{a:N}:{b:N}";
    }

    public bool IsSiblingChat => Kind is MessageThreadKind.Sibling or MessageThreadKind.Siblings;

    /// <summary>Whether a child's phone writes in this chat (the group: every child; the caller checks who may).</summary>
    public bool IncludesChild(Guid childId) => Kind switch
    {
        MessageThreadKind.Child => ChildId == childId,
        MessageThreadKind.Sibling => ChildId == childId || ChildBId == childId,
        MessageThreadKind.Siblings => true,
        _ => false,
    };

    /// <summary>Key of the chat between an adult and a child.</summary>
    public static string ChildKey(Guid userId, Guid childId) => $"{userId:N}:c{childId:N}";

    /// <summary>Stable key of the direct chat between two users, whatever the order.</summary>
    public static string DirectKey(Guid one, Guid other)
    {
        var (a, b) = one.CompareTo(other) < 0 ? (one, other) : (other, one);
        return $"{a:N}:{b:N}";
    }

    public Guid FamilyId { get; private set; }
    public MessageThreadKind Kind { get; private set; }

    /// <summary>"family", or the two user ids for a direct chat. Unique per family.</summary>
    public string Key { get; private set; } = default!;

    public Guid? UserA { get; private set; }
    public Guid? UserB { get; private set; }
    public DateTimeOffset? LastMessageAt { get; private set; }

    /// <summary>Child chats: the child's side of the chat. Sibling chats: the first of the two children.</summary>
    public Guid? ChildId { get; private set; }

    /// <summary>Sibling chats: the second child.</summary>
    public Guid? ChildBId { get; private set; }

    /// <summary>Child chats: how far the child has read (children have no user, so no <see cref="MessageReadState"/>).</summary>
    public DateTimeOffset? ChildReadAt { get; private set; }

    public void MarkChildRead(DateTimeOffset at)
    {
        if (ChildReadAt is not { } r || at > r)
        {
            ChildReadAt = at;
        }
    }

    public bool Includes(Guid userId) => Kind == MessageThreadKind.Family || UserA == userId || UserB == userId;

    public void Touch(DateTimeOffset at) => LastMessageAt = at;
}

/// <summary>A message in a family or direct chat: text, a photo with an optional caption, a voice message, and optionally a link to a task or event.</summary>
public class FamilyMessage : Entity
{
    public const int MaxLength = 2000;

    private FamilyMessage() { }

    public FamilyMessage(MessageThread thread, Guid senderUserId, string? body, Guid? taskId, Guid? eventId, DateTimeOffset now,
        MessagePhoto? photo = null, MessageVoice? voice = null) : this(thread, body, taskId, eventId, now, photo, voice)
    {
        SenderUserId = senderUserId;
    }

    /// <summary>A message from the child's phone in a child chat (text, photo or voice, no links).</summary>
    public static FamilyMessage FromChild(MessageThread thread, string? body, DateTimeOffset now, MessagePhoto? photo = null, MessageVoice? voice = null)
    {
        if (thread.Kind != MessageThreadKind.Child || thread.ChildId is not { } childId)
        {
            throw new DomainException("message.not_child_chat", "Only a child chat takes messages from a child.");
        }

        return new FamilyMessage(thread, body, null, null, now, photo, voice) { SenderChildId = childId };
    }

    /// <summary>A message from a child's phone in a chat between siblings.</summary>
    public static FamilyMessage FromSibling(MessageThread thread, Guid childId, string? body, DateTimeOffset now, MessagePhoto? photo = null,
        MessageVoice? voice = null)
    {
        if (!thread.IsSiblingChat || !thread.IncludesChild(childId))
        {
            throw new DomainException("message.not_sibling_chat", "Only the children of a sibling chat write in it.");
        }

        return new FamilyMessage(thread, body, null, null, now, photo, voice) { SenderChildId = childId };
    }

    private FamilyMessage(MessageThread thread, string? body, Guid? taskId, Guid? eventId, DateTimeOffset now, MessagePhoto? photo, MessageVoice? voice)
    {
        body = body?.Trim() ?? "";
        if ((body.Length == 0 && photo is null && voice is null) || body.Length > MaxLength)
        {
            throw new DomainException("message.body_invalid", $"A message must be 1-{MaxLength} characters.");
        }

        if (voice is not null && (photo is not null || body.Length > 0))
        {
            throw new DomainException("message.voice_alone", "A voice message carries no text or photo.");
        }

        if (voice is not null && (voice.DurationMs < MessageVoice.MinDurationMs || voice.DurationMs > MessageVoice.MaxDurationMs))
        {
            throw new DomainException("message.voice_invalid", "A voice message must be 1 second to 2 minutes long.");
        }

        if (taskId is not null && eventId is not null)
        {
            throw new DomainException("message.one_link", "A message can point at a task or an event, not both.");
        }

        ThreadId = thread.Id;
        FamilyId = thread.FamilyId;
        Body = body;
        PhotoKey = photo?.StorageKey;
        PhotoContentType = photo?.ContentType;
        VoiceKey = voice?.StorageKey;
        VoiceContentType = voice?.ContentType;
        VoiceDurationMs = voice?.DurationMs;
        VoiceWaveform = voice is null ? null : MessageVoice.CleanWaveform(voice.Waveform);
        TaskId = taskId;
        EventId = eventId;
        CreatedAt = now;
        thread.Touch(now);
    }

    public Guid ThreadId { get; private set; }
    public Guid FamilyId { get; private set; }
    /// <summary>The adult who wrote it; null for a message from a child's phone.</summary>
    public Guid? SenderUserId { get; private set; }

    /// <summary>The child who wrote it from their phone (child chats only).</summary>
    public Guid? SenderChildId { get; private set; }

    /// <summary>Empty for a photo sent without a caption.</summary>
    public string Body { get; private set; } = default!;

    /// <summary>Where the encrypted photo is stored (document store key), when the message has one.</summary>
    public string? PhotoKey { get; private set; }
    public string? PhotoContentType { get; private set; }

    /// <summary>Where the encrypted voice recording is stored (document store key), for a voice message.</summary>
    public string? VoiceKey { get; private set; }
    public string? VoiceContentType { get; private set; }
    public int? VoiceDurationMs { get; private set; }

    /// <summary>Loudness bars drawn in the bubble: up to <see cref="MessageVoice.WaveformBars"/> digits 0-9.</summary>
    public string? VoiceWaveform { get; private set; }

    public const int MaxTranscriptLength = 4000;

    /// <summary>The voice message as text, once someone in the chat asked for it ("Metne çevir"). Shared with the whole chat.</summary>
    public string? VoiceTranscript { get; private set; }

    /// <summary>When the transcript was made; counts toward the family's weekly AI limit.</summary>
    public DateTimeOffset? TranscribedAt { get; private set; }

    public void SetTranscript(string text, DateTimeOffset now)
    {
        if (VoiceKey is null)
        {
            throw new DomainException("message.not_voice", "Only a voice message can be turned into text.");
        }

        text = text.Trim();
        VoiceTranscript = text.Length > MaxTranscriptLength ? text[..MaxTranscriptLength] : text;
        TranscribedAt = now;
    }

    /// <summary>The stored files of this message (photo and/or voice), for clean-up.</summary>
    public IEnumerable<string> StoredKeys()
    {
        if (PhotoKey is not null)
        {
            yield return PhotoKey;
        }

        if (VoiceKey is not null)
        {
            yield return VoiceKey;
        }
    }

    public Guid? TaskId { get; private set; }
    public Guid? EventId { get; private set; }
}

/// <summary>A stored photo attached to a message.</summary>
public record MessagePhoto(string StorageKey, string ContentType);

/// <summary>A stored voice recording (AAC in M4A, Ogg/Opus or WebM) with its length and loudness bars for drawing.</summary>
public record MessageVoice(string StorageKey, string ContentType, int DurationMs, string? Waveform)
{
    public const int MinDurationMs = 500;
    public const int MaxDurationMs = 2 * 60 * 1000 + 1500; // two minutes, with slack for the recorder stopping late
    public const int WaveformBars = 48;

    /// <summary>Keeps only digits, at most <see cref="WaveformBars"/>; null when nothing usable is left.</summary>
    public static string? CleanWaveform(string? waveform)
    {
        if (waveform is null)
        {
            return null;
        }

        var digits = new string(waveform.Where(char.IsAsciiDigit).Take(WaveformBars).ToArray());
        return digits.Length == 0 ? null : digits;
    }
}

/// <summary>How far a child's phone has read a sibling chat (children have no user, so no <see cref="MessageReadState"/>).</summary>
public class ChildReadState
{
    private ChildReadState() { }

    public ChildReadState(Guid threadId, Guid childId, DateTimeOffset at)
    {
        ThreadId = threadId;
        ChildId = childId;
        LastReadAt = at;
    }

    public Guid ThreadId { get; private set; }
    public Guid ChildId { get; private set; }
    public DateTimeOffset LastReadAt { get; private set; }

    public void MarkRead(DateTimeOffset at)
    {
        if (at > LastReadAt)
        {
            LastReadAt = at;
        }
    }
}

/// <summary>How far a user has read a thread. Messages after <see cref="LastReadAt"/> from others are unread.</summary>
public class MessageReadState
{
    private MessageReadState() { }

    public MessageReadState(Guid threadId, Guid userId, DateTimeOffset at)
    {
        ThreadId = threadId;
        UserId = userId;
        LastReadAt = at;
    }

    public Guid ThreadId { get; private set; }
    public Guid UserId { get; private set; }
    public DateTimeOffset LastReadAt { get; private set; }

    public void MarkRead(DateTimeOffset at)
    {
        if (at > LastReadAt)
        {
            LastReadAt = at;
        }
    }
}
