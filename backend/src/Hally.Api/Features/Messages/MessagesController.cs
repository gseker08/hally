using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.ChildMode;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Messaging;
using Hally.Infrastructure.Ai;
using Hally.Infrastructure.Persistence;
using Hally.Infrastructure.Storage;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Messages;

/// <param name="Key">"family" for the family chat, "child:{childId}" for a chat with a child's phone, otherwise the other adult's user id.</param>
/// <param name="Kind">Family, Direct or Child.</param>
/// <param name="OtherName">Direct and child chats only. Null for the family chat.</param>
/// <param name="ChildId">Child chats: the child.</param>
/// <param name="Paired">Child chats: the child has a paired phone (child mode), so messages reach them.</param>
/// <param name="ChildBId">A parent's view of a chat between two children: the second child (<c>ChildId</c> is the first).</param>
public record ChatSummaryDto(string Key, string Kind, Guid? OtherUserId, string? OtherName, MessageDto? LastMessage, int Unread,
    Guid? ChildId = null, bool Paired = true, Guid? ChildBId = null);
public record ChatListDto(IReadOnlyList<ChatSummaryDto> Chats, int TotalUnread);

/// <param name="SenderUserId">Null for a message from a child's phone (then <c>SenderChildId</c> is set).</param>
/// <param name="SenderName">Null when the sender is no longer in the family.</param>
/// <param name="Body">Empty for a photo sent without a caption.</param>
/// <param name="LinkTitle">Title of the linked task or event, when it still exists.</param>
/// <param name="HasPhoto">The photo is read from <c>GET .../chats/{key}/messages/{id}/photo</c>.</param>
/// <param name="VoiceDurationMs">Set for a voice message, read from <c>GET .../chats/{key}/messages/{id}/voice</c>.</param>
/// <param name="VoiceWaveform">Loudness bars to draw (digits 0-9), when the recorder sent them.</param>
/// <param name="VoiceTranscript">The voice message as text, once someone in the chat turned it into text.</param>
public record MessageDto(Guid Id, Guid? SenderUserId, string? SenderName, string Body, DateTimeOffset CreatedAt, Guid? TaskId, Guid? EventId, string? LinkTitle,
    bool HasPhoto = false, Guid? SenderChildId = null, int? VoiceDurationMs = null, string? VoiceWaveform = null,
    string? VoiceTranscript = null);

public record TranscriptDto(Guid MessageId, string Text);
public record SendMessageRequest(string Body, Guid? TaskId = null, Guid? EventId = null);

public class SendMessageRequestValidator : AbstractValidator<SendMessageRequest>
{
    public SendMessageRequestValidator()
    {
        RuleFor(x => x.Body).NotEmpty().MaximumLength(FamilyMessage.MaxLength);
        RuleFor(x => x).Must(x => x.TaskId is null || x.EventId is null).WithMessage("Link a task or an event, not both.");
    }
}

/// <summary>
/// Messages between the adults of a family: one family chat everybody shares, plus a direct chat for every pair, plus a
/// chat with each child the caller may reach (<see cref="Family.MayReachChild(FamilyMember, Guid, DateTimeOffset)"/>; the child
/// writes from their paired phone, see <see cref="ChildChatsController"/>).
/// Chats are addressed by key ("family", "child:{childId}" or the other adult's id) and created on the first message.
/// </summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[CaregiverAllowed]
[Route("api/v1/families/{familyId:guid}/chats")]
public class MessagesController(HallyDbContext db, MessagePush push, ChatRealtime realtime, IDocumentStore store, ChildDevicePush childPush, TimeProvider clock,
    ITranscriber transcriber, Billing.EntitlementService entitlements)
    : ControllerBase
{
    public const int MaxPage = 100;
    public const long MaxPhotoBytes = 10 * 1024 * 1024;

    [HttpGet]
    public async Task<ActionResult<ChatListDto>> List(Guid familyId, CancellationToken ct)
    {
        var me = User.UserId();
        var members = await Members(familyId, ct);
        var joinedAt = members.First(m => m.UserId == me).JoinedAt;
        var kids = await ReachableChildren(familyId, me, ct);
        var threads = await db.MessageThreads.AsNoTracking()
            .Where(t => t.FamilyId == familyId && (t.Kind == MessageThreadKind.Family || t.UserA == me || t.UserB == me))
            .ToListAsync(ct);
        // Parents read what the children write to each other (read-only); only chats that have started are listed.
        var siblingThreads = HttpContext.IsParent()
            ? await db.MessageThreads.AsNoTracking()
                .Where(t => t.FamilyId == familyId && (t.Kind == MessageThreadKind.Sibling || t.Kind == MessageThreadKind.Siblings) && t.LastMessageAt != null)
                .OrderByDescending(t => t.LastMessageAt).ToListAsync(ct)
            : [];
        threads.AddRange(siblingThreads);
        var threadIds = threads.Select(t => t.Id).ToList();
        var names = Names(members, kids);

        // Last message and unread count for every chat in two queries (was two per chat; performance test 2026-12-11).
        // LATERAL: each chat reads one row from the (thread_id, created_at) index. EF's own translation numbered every
        // message of every thread (ROW_NUMBER), which got slower as families wrote more.
        var idArray = threadIds.ToArray();
        var lastByThread = (await db.FamilyMessages
                .FromSql($"""
                    SELECT m.* FROM unnest({idArray}) AS t(id)
                    CROSS JOIN LATERAL (SELECT * FROM family_messages f WHERE f.thread_id = t.id ORDER BY f.created_at DESC, f.id DESC LIMIT 1) AS m
                    """)
                .AsNoTracking().ToListAsync(ct))
            .ToDictionary(m => m.ThreadId);
        var unreadByThread = await (
                from m in db.FamilyMessages.AsNoTracking()
                where threadIds.Contains(m.ThreadId) && m.SenderUserId != me
                join r in db.MessageReadStates.AsNoTracking().Where(r => r.UserId == me) on m.ThreadId equals r.ThreadId into rs
                from r in rs.DefaultIfEmpty()
                where m.CreatedAt > (r == null ? joinedAt : r.LastReadAt)
                group m by m.ThreadId into g
                select new { ThreadId = g.Key, Count = g.Count() })
            .ToDictionaryAsync(x => x.ThreadId, x => x.Count, ct);

        (MessageDto? Last, int Unread) Stats(MessageThread? thread)
        {
            if (thread is null)
            {
                return (null, 0);
            }

            var last = lastByThread.GetValueOrDefault(thread.Id);
            return (last is null ? null : ToDto(last, names, null), unreadByThread.GetValueOrDefault(thread.Id));
        }

        var chats = new List<ChatSummaryDto>();
        var family = Stats(threads.FirstOrDefault(t => t.Kind == MessageThreadKind.Family));
        chats.Add(new ChatSummaryDto(MessageThread.FamilyKey, nameof(MessageThreadKind.Family), null, null, family.Last, family.Unread));

        var direct = new List<ChatSummaryDto>();
        foreach (var other in members.Where(m => m.UserId != me))
        {
            var key = MessageThread.DirectKey(me, other.UserId);
            var stats = Stats(threads.FirstOrDefault(t => t.Key == key));
            direct.Add(new ChatSummaryDto(other.UserId.ToString(), nameof(MessageThreadKind.Direct), other.UserId, other.DisplayName, stats.Last, stats.Unread));
        }

        chats.AddRange(direct.OrderByDescending(c => c.LastMessage?.CreatedAt ?? DateTimeOffset.MinValue).ThenBy(c => c.OtherName, StringComparer.CurrentCulture));
        foreach (var kid in kids)
        {
            var stats = Stats(threads.FirstOrDefault(t => t.Key == MessageThread.ChildKey(me, kid.Id)));
            chats.Add(new ChatSummaryDto(ChatRealtime.ChildChatKey(kid.Id), nameof(MessageThreadKind.Child), null, kid.Name, stats.Last, stats.Unread, kid.Id, kid.Paired));
        }

        // The children's own chats come last and do not count toward the badge: the parents look in, nobody waits for their answer.
        var badge = chats.Sum(c => c.Unread);
        foreach (var t in siblingThreads)
        {
            var stats = Stats(t);
            chats.Add(t.Kind == MessageThreadKind.Siblings
                ? new ChatSummaryDto(MessageThread.SiblingsKey, nameof(MessageThreadKind.Siblings), null, null, stats.Last, stats.Unread)
                : new ChatSummaryDto(ParentSiblingKey(t.ChildId!.Value, t.ChildBId!.Value), nameof(MessageThreadKind.Sibling), null,
                    $"{names.GetValueOrDefault(t.ChildId!.Value)} & {names.GetValueOrDefault(t.ChildBId!.Value)}", stats.Last, stats.Unread, t.ChildId, ChildBId: t.ChildBId));
        }

        return new ChatListDto(chats, badge);
    }

    /// <summary>How a parent addresses the chat between two children: "sib:{childId}:{childId}".</summary>
    public static string ParentSiblingKey(Guid a, Guid b) => $"{SiblingRoster.Prefix}{a}:{b}";

    /// <summary>Sibling chats are the children's: parents read them but do not write in them.</summary>
    private static void EnsureWritable(string key)
    {
        if (key == MessageThread.SiblingsKey || key.StartsWith(SiblingRoster.Prefix, StringComparison.Ordinal))
        {
            throw new ForbiddenException("sibling.read_only", "Parents can read the children's chats with each other, not write in them.");
        }
    }

    /// <summary>A page of messages, oldest first. <c>after</c> returns what arrived since (for polling);
    /// <c>before</c> pages back through history. Without either, the latest page.</summary>
    [HttpGet("{key}/messages")]
    public async Task<ActionResult<IReadOnlyList<MessageDto>>> Messages(Guid familyId, string key, [FromQuery] DateTimeOffset? after,
        [FromQuery] DateTimeOffset? before, [FromQuery] int limit = 50, CancellationToken ct = default)
    {
        limit = Math.Clamp(limit, 1, MaxPage);
        var me = User.UserId();
        var members = await Members(familyId, ct);
        var kids = await ReachableChildren(familyId, me, ct);
        var thread = await FindThread(familyId, me, key, members, kids, ct);
        if (thread is null)
        {
            return Array.Empty<MessageDto>();
        }

        var query = db.FamilyMessages.AsNoTracking().Where(m => m.ThreadId == thread.Id);
        List<FamilyMessage> page;
        if (after is { } a)
        {
            var since = a.ToUniversalTime();
            page = await query.Where(m => m.CreatedAt > since).OrderBy(m => m.CreatedAt).ThenBy(m => m.Id).Take(limit).ToListAsync(ct);
        }
        else
        {
            if (before is { } b)
            {
                var until = b.ToUniversalTime();
                query = query.Where(m => m.CreatedAt < until);
            }

            page = await query.OrderByDescending(m => m.CreatedAt).ThenByDescending(m => m.Id).Take(limit).ToListAsync(ct);
            page.Reverse();
        }

        var titles = await LinkTitles(familyId, page, ct);
        var names = Names(members, kids);
        return page.Select(m => ToDto(m, names, titles)).ToList();
    }

    [HttpPost("{key}/messages")]
    [Idempotent]
    [ProducesResponseType<MessageDto>(201)]
    public async Task<IActionResult> Send(Guid familyId, string key, SendMessageRequest request, CancellationToken ct)
    {
        EnsureWritable(key);
        var me = User.UserId();
        var members = await Members(familyId, ct);
        if (request.TaskId is { } taskId && !await db.Tasks.AnyAsync(t => t.FamilyId == familyId && t.Id == taskId, ct))
        {
            throw new DomainException("message.task_not_in_family", "The task does not belong to this family.");
        }

        if (request.EventId is { } eventId && !await db.Events.AnyAsync(e => e.FamilyId == familyId && e.Id == eventId, ct))
        {
            throw new DomainException("message.event_not_in_family", "The event does not belong to this family.");
        }

        return await Store(familyId, key, me, members, await ReachableChildren(familyId, me, ct),
            thread => new FamilyMessage(thread, me, request.Body, request.TaskId, request.EventId, clock.GetUtcNow()), ct);
    }

    /// <summary>Sends a photo (JPEG, PNG, WebP or HEIC, up to 10 MB) with an optional caption. The photo is stored
    /// encrypted like captures, but is not deleted after the capture retention period: it is part of the chat.</summary>
    [HttpPost("{key}/photos")]
    [Idempotent]
    [RequestSizeLimit(MaxPhotoBytes + 64 * 1024)]
    [ProducesResponseType<MessageDto>(201)]
    public async Task<IActionResult> SendPhoto(Guid familyId, string key, IFormFile? file, [FromForm] string? caption, CancellationToken ct)
    {
        EnsureWritable(key);
        var me = User.UserId();
        var members = await Members(familyId, ct);
        var kids = await ReachableChildren(familyId, me, ct);
        ThreadKey(me, key, members, kids, HttpContext.IsParent()); // 404 before reading the upload for a chat that is not the caller's
        await VoiceUpload.EnsureDailyLimitAsync(db, familyId, me, null, clock.GetUtcNow(), ct);
        if (caption?.Trim().Length > FamilyMessage.MaxLength)
        {
            throw new DomainException("message.body_invalid", $"A caption can be up to {FamilyMessage.MaxLength} characters.");
        }

        if (file is null || file.Length == 0 || file.Length > MaxPhotoBytes)
        {
            throw new DomainException("message.photo_invalid", "Send a JPEG, PNG, WebP or HEIC photo up to 10 MB.");
        }

        using var ms = new MemoryStream();
        await file.CopyToAsync(ms, ct);
        var bytes = ms.ToArray();
        // Trust the bytes, not the declared type: the photo is served back with this content type.
        var contentType = PhotoFormat.Detect(bytes)
                          ?? throw new DomainException("message.photo_invalid", "Send a JPEG, PNG, WebP or HEIC photo up to 10 MB.");

        var storageKey = await store.SaveAsync(familyId, bytes, ct);
        try
        {
            return await Store(familyId, key, me, members, kids,
                thread => new FamilyMessage(thread, me, caption, null, null, clock.GetUtcNow(), new MessagePhoto(storageKey, contentType)), ct);
        }
        catch
        {
            await store.DeleteAsync(storageKey, CancellationToken.None);
            throw;
        }
    }

    /// <summary>Sends a voice message (see <see cref="VoiceUpload"/>): the recording with its length and loudness bars.</summary>
    [HttpPost("{key}/voice")]
    [Idempotent]
    [RequestSizeLimit(VoiceUpload.MaxBytes + 64 * 1024)]
    [ProducesResponseType<MessageDto>(201)]
    public async Task<IActionResult> SendVoice(Guid familyId, string key, IFormFile? file, [FromForm] int durationMs, [FromForm] string? waveform,
        CancellationToken ct)
    {
        EnsureWritable(key);
        var me = User.UserId();
        var members = await Members(familyId, ct);
        var kids = await ReachableChildren(familyId, me, ct);
        ThreadKey(me, key, members, kids, HttpContext.IsParent()); // 404 before reading the upload for a chat that is not the caller's
        var (bytes, contentType) = await VoiceUpload.ReadAsync(file, durationMs, ct);
        var storageKey = await store.SaveAsync(familyId, bytes, ct);
        try
        {
            return await Store(familyId, key, me, members, kids,
                thread => new FamilyMessage(thread, me, null, null, null, clock.GetUtcNow(), voice: new MessageVoice(storageKey, contentType, durationMs, waveform)), ct);
        }
        catch
        {
            await store.DeleteAsync(storageKey, CancellationToken.None);
            throw;
        }
    }

    /// <summary>The recording of a voice message, decrypted. Only the people in the chat can play it.</summary>
    [HttpGet("{key}/messages/{messageId:guid}/voice")]
    public async Task<IActionResult> Voice(Guid familyId, string key, Guid messageId, CancellationToken ct)
    {
        var me = User.UserId();
        var thread = await FindThread(familyId, me, key, await Members(familyId, ct), await ReachableChildren(familyId, me, ct), ct)
                     ?? throw new NotFoundException("message.not_found", "Message not found.");
        var message = await db.FamilyMessages.AsNoTracking().FirstOrDefaultAsync(m => m.Id == messageId && m.ThreadId == thread.Id, ct);
        return await VoiceUpload.ServeAsync(this, store, message, ct);
    }

    /// <summary>Turns a voice message into text with the AI provider (the app asks for AI consent first). Done once per
    /// message: the text is kept and everyone in the chat sees it.</summary>
    [HttpPost("{key}/messages/{messageId:guid}/transcript")]
    [Consents.RequiresAiConsent]
    public async Task<ActionResult<TranscriptDto>> Transcribe(Guid familyId, string key, Guid messageId, CancellationToken ct)
    {
        var me = User.UserId();
        var thread = await FindThread(familyId, me, key, await Members(familyId, ct), await ReachableChildren(familyId, me, ct), ct)
                     ?? throw new NotFoundException("message.not_found", "Message not found.");
        var message = await db.FamilyMessages.FirstOrDefaultAsync(m => m.Id == messageId && m.ThreadId == thread.Id, ct)
                      ?? throw new NotFoundException("message.not_found", "Message not found.");
        if (message.VoiceTranscript is { } done)
        {
            return new TranscriptDto(message.Id, done);
        }

        // The recording leaves for the AI service: only its speaker, or a parent, may send it (a child's only by a parent).
        if (message.SenderUserId != me && !HttpContext.IsParent())
        {
            throw new ForbiddenException("message.transcribe_not_allowed", "Only the sender or a parent can turn this voice message into text.");
        }

        // A relative's Kolay mod recording is a grown-up's own voice: nobody else's AI consent covers sending it out.
        if (message.SenderChildId is { } senderChild && await db.Children.AnyAsync(c => c.Id == senderChild && c.FamilyId == familyId && c.Kind == CareKind.Elder, ct))
        {
            throw new ForbiddenException("message.transcribe_elder", "A relative's own voice message can't be sent to the AI service.");
        }

        await entitlements.EnsureCanAskAsync(familyId, ct);

        if (message.VoiceKey is null || await store.ReadAsync(message.VoiceKey, ct) is not { } bytes)
        {
            throw new NotFoundException("message.voice_not_found", "Voice message not found.");
        }

        // The speaker's app language is the best hint; a child's phone has none, so the reader's is used.
        var speaker = message.SenderUserId ?? me;
        var locale = await db.Users.AsNoTracking().Where(u => u.Id == speaker).Select(u => u.Locale).FirstOrDefaultAsync(ct)
                     ?? await db.Users.AsNoTracking().Where(u => u.Id == me).Select(u => u.Locale).FirstOrDefaultAsync(ct);
        var language = locale is { Length: >= 2 } ? locale[..2].ToLowerInvariant() : null;
        var text = await transcriber.TranscribeAsync(bytes, message.VoiceContentType ?? "audio/mp4", language, ct);
        message.SetTranscript(text, clock.GetUtcNow());
        await db.SaveChangesAsync(ct);
        return new TranscriptDto(message.Id, message.VoiceTranscript!);
    }

    /// <summary>The photo of a message, decrypted. Only the people in the chat can read it.</summary>
    [HttpGet("{key}/messages/{messageId:guid}/photo")]
    public async Task<IActionResult> Photo(Guid familyId, string key, Guid messageId, CancellationToken ct)
    {
        var me = User.UserId();
        var thread = await FindThread(familyId, me, key, await Members(familyId, ct), await ReachableChildren(familyId, me, ct), ct)
                     ?? throw new NotFoundException("message.not_found", "Message not found.");
        var message = await db.FamilyMessages.AsNoTracking().FirstOrDefaultAsync(m => m.Id == messageId && m.ThreadId == thread.Id, ct);
        if (message?.PhotoKey is null || await store.ReadAsync(message.PhotoKey, ct) is not { } bytes)
        {
            throw new NotFoundException("message.photo_not_found", "Photo not found.");
        }

        Response.Headers.CacheControl = "private, max-age=31536000, immutable";
        Response.Headers.XContentTypeOptions = "nosniff";
        return File(bytes, message.PhotoContentType ?? "image/jpeg");
    }

    /// <summary>Deletes one of the caller's own messages for everyone. Its photo or recording is deleted too (a photo so leaves the family album).</summary>
    [HttpDelete("{key}/messages/{messageId:guid}")]
    public async Task<IActionResult> Delete(Guid familyId, string key, Guid messageId, CancellationToken ct)
    {
        var me = User.UserId();
        var members = await Members(familyId, ct);
        var thread = await FindThread(familyId, me, key, members, await ReachableChildren(familyId, me, ct), ct)
                     ?? throw new NotFoundException("message.not_found", "Message not found.");
        var message = await db.FamilyMessages.FirstOrDefaultAsync(m => m.Id == messageId && m.ThreadId == thread.Id, ct)
                      ?? throw new NotFoundException("message.not_found", "Message not found.");
        if (message.SenderUserId != me)
        {
            throw new ForbiddenException("message.not_yours", "Only the sender can delete a message.");
        }

        db.FamilyMessages.Remove(message); // the album row goes with it (cascade)
        await db.SaveChangesAsync(ct);
        foreach (var stored in message.StoredKeys())
        {
            await store.DeleteAsync(stored, CancellationToken.None);
        }

        await realtime.MessageDeletedAsync(familyId, thread, messageId, members.Where(m => m.Open && thread.Includes(m.UserId)).Select(m => m.UserId));
        return NoContent();
    }

    private async Task<IActionResult> Store(Guid familyId, string key, Guid me, List<Member> members, List<Kid> kids,
        Func<MessageThread, FamilyMessage> create, CancellationToken ct)
    {
        var thread = await FindThread(familyId, me, key, members, kids, ct) ?? await CreateThread(familyId, me, key, ct);
        db.Attach(thread);
        var message = create(thread);
        db.FamilyMessages.Add(message);
        await db.SaveChangesAsync(ct);

        // Reload so the time is the stored (microsecond) value that read markers compare against.
        var saved = await db.FamilyMessages.AsNoTracking().FirstAsync(m => m.Id == message.Id, ct);
        await MarkRead(thread.Id, me, saved.CreatedAt, ct);

        var names = Names(members, kids);
        var dto = ToDto(saved, names, await LinkTitles(familyId, [saved], ct));
        var participants = members.Where(m => m.Open && thread.Includes(m.UserId)).Select(m => m.UserId).ToList();
        await realtime.MessageSentAsync(familyId, thread, dto, participants);
        var recipients = participants.Where(id => id != me).ToList();
        await push.SendAsync(familyId, thread, names.GetValueOrDefault(me, ""), saved, recipients, me, ct);
        if (thread.ChildId is { } childId)
        {
            var family = await db.Families.AsNoTracking().Include(f => f.Children).FirstAsync(f => f.Id == familyId, ct);
            // A relative's Kolay mod phone is a grown-up's phone: the children's night hours don't silence it.
            var elder = family.Children.Any(c => c.Id == childId && c.IsElder);
            await ChildChatPush.SendAsync(childPush, familyId, childId, me, names.GetValueOrDefault(me, ""), saved,
                !elder && family.InChildQuietHours(clock.GetUtcNow()), ct);
        }

        return StatusCode(201, dto);
    }

    /// <summary>Marks everything in the chat as read for the caller.</summary>
    [HttpPost("{key}/read")]
    public async Task<IActionResult> Read(Guid familyId, string key, CancellationToken ct)
    {
        var me = User.UserId();
        var thread = await FindThread(familyId, me, key, await Members(familyId, ct), await ReachableChildren(familyId, me, ct), ct);
        if (thread is not null)
        {
            var latest = await db.FamilyMessages.Where(m => m.ThreadId == thread.Id).MaxAsync(m => (DateTimeOffset?)m.CreatedAt, ct);
            if (latest is { } at)
            {
                await MarkRead(thread.Id, me, at, ct);
            }
        }

        return NoContent();
    }

    /// <param name="Open">False for a caregiver whose access ended: they keep their name in the chat but get no new messages.</param>
    private record Member(Guid UserId, string DisplayName, DateTimeOffset JoinedAt, bool Open);

    /// <summary>A child the caller may write to.</summary>
    private record Kid(Guid Id, string Name, bool Paired);

    private static Guid? ChildIdOf(string key) =>
        key.StartsWith(ChatRealtime.ChildPrefix, StringComparison.Ordinal) && Guid.TryParse(key[ChatRealtime.ChildPrefix.Length..], out var id) ? id : null;

    /// <summary>The children the caller may message (and be messaged by), in the family's order.</summary>
    private async Task<List<Kid>> ReachableChildren(Guid familyId, Guid me, CancellationToken ct)
    {
        var family = await db.Families.AsNoTracking().Include(f => f.Members).Include(f => f.Children).FirstAsync(f => f.Id == familyId, ct);
        var member = family.Members.First(m => m.UserId == me);
        var now = clock.GetUtcNow();
        var paired = await db.ChildDevices.AsNoTracking().Where(d => d.FamilyId == familyId && d.RevokedAt == null).Select(d => d.ChildId).Distinct().ToListAsync(ct);
        return family.Children.Where(c => family.MayReachChild(member, c.Id, now)).OrderBy(c => c.CreatedAt).ThenBy(c => c.FirstName, StringComparer.CurrentCulture).Select(c => new Kid(c.Id, c.FirstName, paired.Contains(c.Id))).ToList();
    }

    private static Dictionary<Guid, string> Names(List<Member> members, List<Kid> kids)
    {
        var names = members.ToDictionary(m => m.UserId, m => m.DisplayName);
        foreach (var k in kids)
        {
            names[k.Id] = k.Name;
        }

        return names;
    }

    private async Task<List<Member>> Members(Guid familyId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        return (await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId)
            .Join(db.Users, m => m.UserId, u => u.Id, (m, u) => new { m.UserId, u.DisplayName, m.CreatedAt, m.AccessUntil })
            .OrderBy(m => m.CreatedAt).ToListAsync(ct))
            .Select(m => new Member(m.UserId, m.DisplayName, m.CreatedAt, m.AccessUntil is not { } until || until > now)).ToList();
    }

    /// <summary>The thread behind a key, or null when nobody has written yet. Throws 404 for a key that is not a chat of the caller.</summary>
    private async Task<MessageThread?> FindThread(Guid familyId, Guid me, string key, List<Member> members, List<Kid> kids, CancellationToken ct)
    {
        var threadKey = ThreadKey(me, key, members, kids, HttpContext.IsParent());
        return await db.MessageThreads.AsNoTracking().FirstOrDefaultAsync(t => t.FamilyId == familyId && t.Key == threadKey, ct);
    }

    private static string ThreadKey(Guid me, string key, List<Member> members, List<Kid> kids, bool parent)
    {
        if (key == MessageThread.FamilyKey)
        {
            return MessageThread.FamilyKey;
        }

        if (key == MessageThread.SiblingsKey)
        {
            return parent ? MessageThread.SiblingsKey : throw new NotFoundException("chat.not_found", "Chat not found.");
        }

        if (key.StartsWith(SiblingRoster.Prefix, StringComparison.Ordinal))
        {
            var parts = key[SiblingRoster.Prefix.Length..].Split(':');
            return parent && parts.Length == 2 && Guid.TryParse(parts[0], out var a) && Guid.TryParse(parts[1], out var b) && a != b
                   && kids.Any(k => k.Id == a) && kids.Any(k => k.Id == b)
                ? MessageThread.SiblingKey(a, b)
                : throw new NotFoundException("chat.not_found", "Chat not found.");
        }

        if (ChildIdOf(key) is { } childId)
        {
            return kids.Any(k => k.Id == childId)
                ? MessageThread.ChildKey(me, childId)
                : throw new NotFoundException("chat.not_found", "Chat not found.");
        }

        if (Guid.TryParse(key, out var other) && other != me && members.Any(m => m.UserId == other))
        {
            return MessageThread.DirectKey(me, other);
        }

        throw new NotFoundException("chat.not_found", "Chat not found.");
    }

    private async Task<MessageThread> CreateThread(Guid familyId, Guid me, string key, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var thread = key == MessageThread.FamilyKey ? MessageThread.ForFamily(familyId, now)
            : ChildIdOf(key) is { } childId ? MessageThread.WithChild(familyId, me, childId, now)
            : MessageThread.Direct(familyId, me, Guid.Parse(key), now);
        db.MessageThreads.Add(thread);
        try
        {
            await db.SaveChangesAsync(ct);
            db.Entry(thread).State = EntityState.Detached;
            return thread;
        }
        catch (DbUpdateException ex) when (ex.InnerException is Npgsql.PostgresException { SqlState: "23505" })
        {
            // Both adults wrote the first message at the same moment: use the thread the other request created.
            db.Entry(thread).State = EntityState.Detached;
            return await db.MessageThreads.AsNoTracking().FirstAsync(t => t.FamilyId == familyId && t.Key == thread.Key, ct);
        }
    }

    private async Task MarkRead(Guid threadId, Guid userId, DateTimeOffset at, CancellationToken ct)
    {
        var state = await db.MessageReadStates.FirstOrDefaultAsync(r => r.ThreadId == threadId && r.UserId == userId, ct);
        if (state is null)
        {
            db.MessageReadStates.Add(new MessageReadState(threadId, userId, at));
        }
        else
        {
            state.MarkRead(at);
        }

        await db.SaveChangesAsync(ct);
    }

    private async Task<Dictionary<Guid, string>> LinkTitles(Guid familyId, IReadOnlyCollection<FamilyMessage> messages, CancellationToken ct)
    {
        var taskIds = messages.Where(m => m.TaskId != null).Select(m => m.TaskId!.Value).Distinct().ToList();
        var eventIds = messages.Where(m => m.EventId != null).Select(m => m.EventId!.Value).Distinct().ToList();
        var titles = new Dictionary<Guid, string>();
        if (taskIds.Count > 0)
        {
            foreach (var t in await db.Tasks.AsNoTracking().Where(t => t.FamilyId == familyId && taskIds.Contains(t.Id)).Select(t => new { t.Id, t.Title }).ToListAsync(ct))
            {
                titles[t.Id] = t.Title;
            }
        }

        if (eventIds.Count > 0)
        {
            foreach (var e in await db.Events.AsNoTracking().Where(e => e.FamilyId == familyId && eventIds.Contains(e.Id)).Select(e => new { e.Id, e.Title }).ToListAsync(ct))
            {
                titles[e.Id] = e.Title;
            }
        }

        return titles;
    }

    /// <summary><paramref name="names"/> holds adults by user id and children by child id.</summary>
    internal static MessageDto ToDto(FamilyMessage m, IReadOnlyDictionary<Guid, string> names, Dictionary<Guid, string>? titles) =>
        new(m.Id, m.SenderUserId, (m.SenderUserId ?? m.SenderChildId) is { } sender ? names.GetValueOrDefault(sender) : null, m.Body, m.CreatedAt,
            m.TaskId, m.EventId, (m.TaskId ?? m.EventId) is { } link && titles is not null ? titles.GetValueOrDefault(link) : null,
            m.PhotoKey is not null, m.SenderChildId, m.VoiceKey is null ? null : m.VoiceDurationMs ?? 0, m.VoiceKey is null ? null : m.VoiceWaveform, m.VoiceTranscript);
}

/// <summary>Recognises the photo formats chats accept from their first bytes.</summary>
public static class PhotoFormat
{
    public static string? Detect(ReadOnlySpan<byte> b)
    {
        if (b.Length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF)
        {
            return "image/jpeg";
        }

        if (b.Length >= 8 && b[..8].SequenceEqual(new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A }))
        {
            return "image/png";
        }

        if (b.Length >= 12 && b[..4].SequenceEqual("RIFF"u8) && b[8..12].SequenceEqual("WEBP"u8))
        {
            return "image/webp";
        }

        // ISO base media file: "ftyp" at offset 4, then a HEIF brand.
        if (b.Length >= 12 && b[4..8].SequenceEqual("ftyp"u8))
        {
            var brand = System.Text.Encoding.ASCII.GetString(b[8..12]);
            if (brand is "heic" or "heix" or "hevc" or "heim" or "heis" or "mif1" or "msf1")
            {
                return "image/heic";
            }
        }

        return null;
    }
}

/// <summary>Voice messages: up to two minutes, recorded on the phone as AAC (M4A), Ogg/Opus or WebM. Stored encrypted like
/// photos and kept as part of the chat until the message, the sender's account or the family is deleted.</summary>
public static class VoiceUpload
{
    public const int MaxBytes = 5 * 1024 * 1024;

    /// <summary>Voice messages one person (or one child's phone) may send in 24 hours, so storage cannot be filled.</summary>
    public const int MaxPerDay = 100;

    public static async Task EnsureDailyLimitAsync(HallyDbContext db, Guid familyId, Guid? userId, Guid? childId, DateTimeOffset now, CancellationToken ct)
    {
        var since = now.AddDays(-1);
        var sent = await db.FamilyMessages.CountAsync(m => m.FamilyId == familyId && m.VoiceKey != null && m.CreatedAt >= since &&
                                                          (userId != null ? m.SenderUserId == userId : m.SenderChildId == childId), ct);
        if (sent >= MaxPerDay)
        {
            throw new DomainException("message.voice_limit", $"At most {MaxPerDay} voice messages can be sent in a day.");
        }
    }
    private const string Invalid = "Send a voice recording (M4A, Ogg or WebM) up to 2 minutes and 5 MB.";

    public static async Task<(byte[] Bytes, string ContentType)> ReadAsync(IFormFile? file, int durationMs, CancellationToken ct)
    {
        if (file is null || file.Length == 0 || file.Length > MaxBytes)
        {
            throw new DomainException("message.voice_invalid", Invalid);
        }

        if (durationMs < MessageVoice.MinDurationMs || durationMs > MessageVoice.MaxDurationMs)
        {
            throw new DomainException("message.voice_invalid", "A voice message must be 1 second to 2 minutes long.");
        }

        using var ms = new MemoryStream();
        await file.CopyToAsync(ms, ct);
        var bytes = ms.ToArray();
        // Trust the bytes, not the declared type: the recording is served back with this content type.
        var contentType = AudioFormat.Detect(bytes) ?? throw new DomainException("message.voice_invalid", Invalid);
        return (bytes, contentType);
    }

    public static async Task<IActionResult> ServeAsync(ControllerBase controller, IDocumentStore store, FamilyMessage? message, CancellationToken ct)
    {
        if (message?.VoiceKey is null || await store.ReadAsync(message.VoiceKey, ct) is not { } bytes)
        {
            throw new NotFoundException("message.voice_not_found", "Voice message not found.");
        }

        controller.Response.Headers.CacheControl = "private, max-age=31536000, immutable";
        controller.Response.Headers.XContentTypeOptions = "nosniff";
        return controller.File(bytes, message.VoiceContentType ?? "audio/mp4", enableRangeProcessing: true);
    }
}

/// <summary>Recognises the audio formats voice messages accept from their first bytes.</summary>
public static class AudioFormat
{
    public static string? Detect(ReadOnlySpan<byte> b)
    {
        // MP4/M4A: "ftyp" at offset 4 with an audio or generic brand (HEIF photo brands are not audio).
        if (b.Length >= 12 && b[4..8].SequenceEqual("ftyp"u8))
        {
            var brand = System.Text.Encoding.ASCII.GetString(b[8..12]);
            return brand is "M4A " or "M4B " or "mp41" or "mp42" or "isom" or "iso2" or "iso4" or "iso5" or "iso6" or "dash" or "3gp4" or "3gp5" or "3gp6"
                ? "audio/mp4"
                : null;
        }

        if (b.Length >= 4 && b[..4].SequenceEqual("OggS"u8))
        {
            return "audio/ogg";
        }

        if (b.Length >= 4 && b[0] == 0x1A && b[1] == 0x45 && b[2] == 0xDF && b[3] == 0xA3)
        {
            return "audio/webm";
        }

        // Raw AAC in ADTS frames.
        if (b.Length >= 2 && b[0] == 0xFF && (b[1] & 0xF6) == 0xF0)
        {
            return "audio/aac";
        }

        return null;
    }
}
