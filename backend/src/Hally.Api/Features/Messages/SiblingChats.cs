using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.ChildMode;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Messaging;
using Hally.Infrastructure.Persistence;
using Hally.Infrastructure.Storage;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Messages;

/// <summary>Who writes in the sibling chats: the family's children (not "Yakınım" profiles) with a paired phone, in the family's order.
/// Empty when the parents turned <see cref="Family.SiblingChat"/> off.</summary>
public static class SiblingRoster
{
    public sealed record Sibling(Guid Id, string Name);

    /// <summary>Key the child's phone uses for the chat with one sibling ("sib:{childId}") or for the group ("sib:all").</summary>
    public const string Prefix = "sib:";

    public const string GroupSegment = "all";

    /// <summary>The "Kardeşler" group opens from three paired children: with two it would repeat their 1:1 chat.</summary>
    public const int GroupFrom = 3;

    public static async Task<List<Sibling>> LoadAsync(HallyDbContext db, Guid familyId, CancellationToken ct)
    {
        var family = await db.Families.AsNoTracking().Include(f => f.Children).FirstAsync(f => f.Id == familyId, ct);
        if (!family.SiblingChat)
        {
            return [];
        }

        var paired = await db.ChildDevices.AsNoTracking().Where(d => d.FamilyId == familyId && d.RevokedAt == null).Select(d => d.ChildId).Distinct().ToListAsync(ct);
        return family.Children.Where(c => !c.IsElder && paired.Contains(c.Id))
            .OrderBy(c => c.CreatedAt).ThenBy(c => c.FirstName, StringComparer.CurrentCulture)
            .Select(c => new Sibling(c.Id, c.FirstName)).ToList();
    }

    /// <summary>The chats the child's phone lists after the adults: one per sibling, then the group.</summary>
    public static async Task<List<ChatSummaryDto>> ChatsAsync(HallyDbContext db, Guid familyId, Guid me, CancellationToken ct)
    {
        var siblings = await LoadAsync(db, familyId, ct);
        if (siblings.All(s => s.Id != me) || siblings.Count < 2)
        {
            return [];
        }

        var names = siblings.ToDictionary(s => s.Id, s => s.Name);
        var keys = siblings.Where(s => s.Id != me).Select(s => MessageThread.SiblingKey(me, s.Id)).Append(MessageThread.SiblingsKey).ToList();
        var threads = await db.MessageThreads.AsNoTracking().Where(t => t.FamilyId == familyId && keys.Contains(t.Key)).ToListAsync(ct);
        var ids = threads.Select(t => t.Id).ToList();
        var reads = await db.ChildReadStates.AsNoTracking().Where(r => r.ChildId == me && ids.Contains(r.ThreadId)).ToDictionaryAsync(r => r.ThreadId, r => r.LastReadAt, ct);

        async Task<(MessageDto? Last, int Unread)> Stats(string key)
        {
            var thread = threads.FirstOrDefault(t => t.Key == key);
            if (thread is null)
            {
                return (null, 0);
            }

            var last = await db.FamilyMessages.AsNoTracking().Where(m => m.ThreadId == thread.Id)
                .OrderByDescending(m => m.CreatedAt).ThenByDescending(m => m.Id).FirstOrDefaultAsync(ct);
            var since = reads.TryGetValue(thread.Id, out var r) ? r : DateTimeOffset.MinValue;
            var unread = await db.FamilyMessages.CountAsync(m => m.ThreadId == thread.Id && m.SenderChildId != me && m.CreatedAt > since, ct);
            return (last is null ? null : MessagesController.ToDto(last, names, null), unread);
        }

        var chats = new List<ChatSummaryDto>();
        foreach (var s in siblings.Where(s => s.Id != me))
        {
            var (last, unread) = await Stats(MessageThread.SiblingKey(me, s.Id));
            chats.Add(new ChatSummaryDto(Prefix + s.Id, nameof(MessageThreadKind.Sibling), null, s.Name, last, unread, s.Id));
        }

        if (siblings.Count >= GroupFrom)
        {
            var (last, unread) = await Stats(MessageThread.SiblingsKey);
            chats.Add(new ChatSummaryDto(Prefix + GroupSegment, nameof(MessageThreadKind.Siblings), null, null, last, unread));
        }

        return chats;
    }
}

/// <summary>
/// The child's phone (child mode) writes to brothers and sisters: <c>{key}</c> is the sibling's child id, or <c>all</c> for the
/// "Kardeşler" group (three or more paired children). Text, photos and voice messages, like the chats with adults.
/// The parents can read these chats (read-only, in their Mesajlar); the parents can turn sibling chats off
/// (<see cref="Family.SiblingChat"/>). While the child's phone is locked (time is up, bedtime) the child cannot write to siblings;
/// a locked or sleeping sibling gets no notification, the message waits in the chat.
/// </summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.Policy)]
[Route("api/v1/child/siblings/{key}")]
public class SiblingChatsController(HallyDbContext db, IDocumentStore store, ChildDevicePush push, ChildModeService childMode, TimeProvider clock)
    : ControllerBase
{
    private Guid FamilyId => User.ChildFamilyId();
    private Guid ChildId => User.ChildId();

    [HttpGet("messages")]
    public async Task<ActionResult<IReadOnlyList<MessageDto>>> Messages(string key, [FromQuery] DateTimeOffset? after, [FromQuery] DateTimeOffset? before,
        [FromQuery] int limit = 50, CancellationToken ct = default)
    {
        limit = Math.Clamp(limit, 1, MessagesController.MaxPage);
        var ctx = await LoadAsync(key, ct);
        var thread = await FindThread(ctx, ct);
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

        return page.Select(m => MessagesController.ToDto(m, ctx.Names, null)).ToList();
    }

    [HttpPost("messages")]
    [ProducesResponseType<MessageDto>(201)]
    public async Task<IActionResult> Send(string key, ChildSendMessageRequest request, CancellationToken ct)
    {
        var ctx = await LoadAsync(key, ct);
        await EnsureAwakeAsync(ct);
        return await Store(ctx, thread => FamilyMessage.FromSibling(thread, ChildId, request.Body, clock.GetUtcNow()), ct);
    }

    [HttpPost("photos")]
    [RequestSizeLimit(MessagesController.MaxPhotoBytes + 64 * 1024)]
    [ProducesResponseType<MessageDto>(201)]
    public async Task<IActionResult> SendPhoto(string key, IFormFile? file, [FromForm] string? caption, CancellationToken ct)
    {
        var ctx = await LoadAsync(key, ct);
        await EnsureAwakeAsync(ct);
        if (caption?.Trim().Length > FamilyMessage.MaxLength)
        {
            throw new DomainException("message.body_invalid", $"A caption can be up to {FamilyMessage.MaxLength} characters.");
        }

        if (file is null || file.Length == 0 || file.Length > MessagesController.MaxPhotoBytes)
        {
            throw new DomainException("message.photo_invalid", "Send a JPEG, PNG, WebP or HEIC photo up to 10 MB.");
        }

        using var ms = new MemoryStream();
        await file.CopyToAsync(ms, ct);
        var bytes = ms.ToArray();
        var contentType = PhotoFormat.Detect(bytes) ?? throw new DomainException("message.photo_invalid", "Send a JPEG, PNG, WebP or HEIC photo up to 10 MB.");
        var storageKey = await store.SaveAsync(FamilyId, bytes, ct);
        try
        {
            return await Store(ctx, thread => FamilyMessage.FromSibling(thread, ChildId, caption, clock.GetUtcNow(), new MessagePhoto(storageKey, contentType)), ct);
        }
        catch
        {
            await store.DeleteAsync(storageKey, CancellationToken.None);
            throw;
        }
    }

    [HttpPost("voice")]
    [RequestSizeLimit(VoiceUpload.MaxBytes + 64 * 1024)]
    [ProducesResponseType<MessageDto>(201)]
    public async Task<IActionResult> SendVoice(string key, IFormFile? file, [FromForm] int durationMs, [FromForm] string? waveform, CancellationToken ct)
    {
        var ctx = await LoadAsync(key, ct);
        await EnsureAwakeAsync(ct);
        await VoiceUpload.EnsureDailyLimitAsync(db, FamilyId, null, ChildId, clock.GetUtcNow(), ct);
        var (bytes, contentType) = await VoiceUpload.ReadAsync(file, durationMs, ct);
        var storageKey = await store.SaveAsync(FamilyId, bytes, ct);
        try
        {
            return await Store(ctx,
                thread => FamilyMessage.FromSibling(thread, ChildId, null, clock.GetUtcNow(), voice: new MessageVoice(storageKey, contentType, durationMs, waveform)), ct);
        }
        catch
        {
            await store.DeleteAsync(storageKey, CancellationToken.None);
            throw;
        }
    }

    [HttpGet("messages/{messageId:guid}/voice")]
    public async Task<IActionResult> Voice(string key, Guid messageId, CancellationToken ct)
    {
        var thread = await FindThread(await LoadAsync(key, ct), ct) ?? throw new NotFoundException("message.not_found", "Message not found.");
        var message = await db.FamilyMessages.AsNoTracking().FirstOrDefaultAsync(m => m.Id == messageId && m.ThreadId == thread.Id, ct);
        return await VoiceUpload.ServeAsync(this, store, message, ct);
    }

    [HttpGet("messages/{messageId:guid}/photo")]
    public async Task<IActionResult> Photo(string key, Guid messageId, CancellationToken ct)
    {
        var thread = await FindThread(await LoadAsync(key, ct), ct) ?? throw new NotFoundException("message.not_found", "Message not found.");
        var message = await db.FamilyMessages.AsNoTracking().FirstOrDefaultAsync(m => m.Id == messageId && m.ThreadId == thread.Id, ct);
        if (message?.PhotoKey is null || await store.ReadAsync(message.PhotoKey, ct) is not { } bytes)
        {
            throw new NotFoundException("message.photo_not_found", "Photo not found.");
        }

        Response.Headers.CacheControl = "private, max-age=31536000, immutable";
        Response.Headers.XContentTypeOptions = "nosniff";
        return File(bytes, message.PhotoContentType ?? "image/jpeg");
    }

    [HttpPost("read")]
    public async Task<IActionResult> Read(string key, CancellationToken ct)
    {
        var thread = await FindThread(await LoadAsync(key, ct), ct);
        if (thread is not null && await db.FamilyMessages.Where(m => m.ThreadId == thread.Id).MaxAsync(m => (DateTimeOffset?)m.CreatedAt, ct) is { } at)
        {
            await MarkReadAsync(thread.Id, at, ct);
        }

        return NoContent();
    }

    /// <param name="Other">The sibling of a 1:1 chat; null for the group.</param>
    private sealed record Ctx(string ThreadKey, SiblingRoster.Sibling? Other, List<SiblingRoster.Sibling> Siblings, Dictionary<Guid, string> Names);

    private async Task<Ctx> LoadAsync(string key, CancellationToken ct)
    {
        var siblings = await SiblingRoster.LoadAsync(db, FamilyId, ct);
        if (siblings.All(s => s.Id != ChildId))
        {
            throw new NotFoundException("chat.not_found", "Chat not found.");
        }

        var names = siblings.ToDictionary(s => s.Id, s => s.Name);
        if (key == SiblingRoster.GroupSegment && siblings.Count >= SiblingRoster.GroupFrom)
        {
            return new Ctx(MessageThread.SiblingsKey, null, siblings, names);
        }

        if (Guid.TryParse(key, out var otherId) && otherId != ChildId && siblings.FirstOrDefault(s => s.Id == otherId) is { } other)
        {
            return new Ctx(MessageThread.SiblingKey(ChildId, otherId), other, siblings, names);
        }

        throw new NotFoundException("chat.not_found", "Chat not found.");
    }

    /// <summary>Time is up or it is bedtime: the phone is for calling the parents only, not for chatting.</summary>
    private async Task EnsureAwakeAsync(CancellationToken ct)
    {
        if ((await childMode.ScreenAsync(FamilyId, ChildId, ct)).Locked)
        {
            throw new ForbiddenException("sibling.locked", "Sibling chats wait until the screen opens again.");
        }
    }

    private Task<MessageThread?> FindThread(Ctx ctx, CancellationToken ct) =>
        db.MessageThreads.AsNoTracking().FirstOrDefaultAsync(t => t.FamilyId == FamilyId && t.Key == ctx.ThreadKey, ct);

    private async Task<IActionResult> Store(Ctx ctx, Func<MessageThread, FamilyMessage> create, CancellationToken ct)
    {
        var thread = await FindThread(ctx, ct) ?? await CreateThread(ctx, ct);
        db.Attach(thread);
        var message = create(thread);
        db.FamilyMessages.Add(message);
        await db.SaveChangesAsync(ct);
        var saved = await db.FamilyMessages.AsNoTracking().FirstAsync(m => m.Id == message.Id, ct);
        await MarkReadAsync(thread.Id, saved.CreatedAt, ct);

        var family = await db.Families.AsNoTracking().FirstAsync(f => f.Id == FamilyId, ct);
        var quiet = family.InChildQuietHours(clock.GetUtcNow());
        var me = ctx.Names.GetValueOrDefault(ChildId, "");
        List<SiblingRoster.Sibling> recipients = ctx.Other is { } o ? [o] : ctx.Siblings.Where(s => s.Id != ChildId).ToList();
        foreach (var r in recipients)
        {
            // A sibling whose phone is locked (time up, bedtime) or in the night hours sees the message when the phone opens.
            if (quiet || (await childMode.ScreenAsync(FamilyId, r.Id, ct)).Locked)
            {
                continue;
            }

            var chatKey = SiblingRoster.Prefix + (ctx.Other is null ? SiblingRoster.GroupSegment : ChildId.ToString());
            await push.SendAsync(FamilyId, r.Id,
                lang => (ctx.Other is null ? $"{me} · {Texts.Get(lang, "message.siblingsChat")}" : me, MessagePush.Preview(saved, lang)), ct,
                kind: "ChildMessage", extra: new Dictionary<string, string> { ["chatKey"] = chatKey });
        }

        return StatusCode(201, MessagesController.ToDto(saved, ctx.Names, null));
    }

    private async Task MarkReadAsync(Guid threadId, DateTimeOffset at, CancellationToken ct)
    {
        var state = await db.ChildReadStates.FirstOrDefaultAsync(r => r.ThreadId == threadId && r.ChildId == ChildId, ct);
        if (state is null)
        {
            db.ChildReadStates.Add(new ChildReadState(threadId, ChildId, at));
        }
        else
        {
            state.MarkRead(at);
        }

        await db.SaveChangesAsync(ct);
    }

    private async Task<MessageThread> CreateThread(Ctx ctx, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var thread = ctx.Other is { } other ? MessageThread.BetweenSiblings(FamilyId, ChildId, other.Id, now) : MessageThread.ForSiblings(FamilyId, now);
        db.MessageThreads.Add(thread);
        try
        {
            await db.SaveChangesAsync(ct);
            db.Entry(thread).State = EntityState.Detached;
            return thread;
        }
        catch (DbUpdateException ex) when (ex.InnerException is Npgsql.PostgresException { SqlState: "23505" })
        {
            db.Entry(thread).State = EntityState.Detached;
            return await db.MessageThreads.AsNoTracking().FirstAsync(t => t.FamilyId == FamilyId && t.Key == thread.Key, ct);
        }
    }
}
