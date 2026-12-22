using FluentValidation;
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

public record ChildSendMessageRequest(string Body);

public class ChildSendMessageRequestValidator : AbstractValidator<ChildSendMessageRequest>
{
    public ChildSendMessageRequestValidator() => RuleFor(x => x.Body).NotEmpty().MaximumLength(FamilyMessage.MaxLength);
}

/// <summary>Pushes an adult's message to the child's phone. Children's phones stay quiet in the night hours
/// (<see cref="Family.InChildQuietHours"/>): the message waits in the chat.</summary>
public static class ChildChatPush
{
    public static async Task SendAsync(ChildDevicePush push, Guid familyId, Guid childId, Guid senderId, string senderName, FamilyMessage message,
        bool quiet, CancellationToken ct)
    {
        if (quiet)
        {
            return;
        }

        var first = senderName.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? senderName;
        await push.SendAsync(familyId, childId, lang => (first, MessagePush.Preview(message, lang)), ct, extra: new Dictionary<string, string> { ["kind"] = "ChildMessage", ["chatKey"] = senderId.ToString() });
    }
}

/// <summary>
/// The child's phone (child mode) chats with the adults who may reach the child: the parents always, a family member
/// in whose scope the child is, a caregiver only when the parents allow it (<see cref="Family.MayReachChild(FamilyMember, Guid, DateTimeOffset)"/>).
/// A chat is addressed by the adult's user id. The child sends text, photos and voice messages, and cannot delete messages.
/// The list also holds the sibling chats (keys "sib:{childId}" and "sib:all"), served by <see cref="SiblingChatsController"/>.
/// </summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.Policy)]
[Route("api/v1/child/chats")]
public class ChildChatsController(HallyDbContext db, MessagePush push, ChatRealtime realtime, IDocumentStore store, TimeProvider clock) : ControllerBase
{
    private Guid FamilyId => User.ChildFamilyId();
    private Guid ChildId => User.ChildId();

    [HttpGet]
    public async Task<ActionResult<ChatListDto>> List(CancellationToken ct)
    {
        var ctx = await LoadAsync(ct);
        var keys = ctx.Adults.Select(a => MessageThread.ChildKey(a.UserId, ChildId)).ToList();
        var threads = await db.MessageThreads.AsNoTracking().Where(t => t.FamilyId == FamilyId && keys.Contains(t.Key)).ToListAsync(ct);
        var chats = new List<ChatSummaryDto>();
        foreach (var adult in ctx.Adults)
        {
            var thread = threads.FirstOrDefault(t => t.UserA == adult.UserId);
            MessageDto? last = null;
            var unread = 0;
            if (thread is not null)
            {
                var m = await db.FamilyMessages.AsNoTracking().Where(x => x.ThreadId == thread.Id)
                    .OrderByDescending(x => x.CreatedAt).ThenByDescending(x => x.Id).FirstOrDefaultAsync(ct);
                last = m is null ? null : MessagesController.ToDto(m, ctx.Names, null);
                var since = thread.ChildReadAt ?? DateTimeOffset.MinValue;
                unread = await db.FamilyMessages.CountAsync(x => x.ThreadId == thread.Id && x.SenderChildId == null && x.CreatedAt > since, ct);
            }

            chats.Add(new ChatSummaryDto(adult.UserId.ToString(), nameof(MessageThreadKind.Child), adult.UserId, adult.Name, last, unread, ChildId));
        }

        // Then brothers and sisters with a paired phone (and the "Kardeşler" group from three), see SiblingChatsController.
        chats.AddRange(await SiblingRoster.ChatsAsync(db, FamilyId, ChildId, ct));

        return new ChatListDto(chats, chats.Sum(c => c.Unread));
    }

    [HttpGet("{userId:guid}/messages")]
    public async Task<ActionResult<IReadOnlyList<MessageDto>>> Messages(Guid userId, [FromQuery] DateTimeOffset? after, [FromQuery] DateTimeOffset? before,
        [FromQuery] int limit = 50, CancellationToken ct = default)
    {
        limit = Math.Clamp(limit, 1, MessagesController.MaxPage);
        var ctx = await LoadAsync(ct);
        var thread = await FindThread(ctx, userId, ct);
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

    [HttpPost("{userId:guid}/messages")]
    [ProducesResponseType<MessageDto>(201)]
    public async Task<IActionResult> Send(Guid userId, ChildSendMessageRequest request, CancellationToken ct)
    {
        var ctx = await LoadAsync(ct);
        return await Store(ctx, userId, thread => FamilyMessage.FromChild(thread, request.Body, clock.GetUtcNow()), ct);
    }

    [HttpPost("{userId:guid}/photos")]
    [RequestSizeLimit(MessagesController.MaxPhotoBytes + 64 * 1024)]
    [ProducesResponseType<MessageDto>(201)]
    public async Task<IActionResult> SendPhoto(Guid userId, IFormFile? file, [FromForm] string? caption, CancellationToken ct)
    {
        var ctx = await LoadAsync(ct);
        Adult(ctx, userId);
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
            return await Store(ctx, userId, thread => FamilyMessage.FromChild(thread, caption, clock.GetUtcNow(), new MessagePhoto(storageKey, contentType)), ct);
        }
        catch
        {
            await store.DeleteAsync(storageKey, CancellationToken.None);
            throw;
        }
    }

    /// <summary>Sends a voice message (see <see cref="VoiceUpload"/>).</summary>
    [HttpPost("{userId:guid}/voice")]
    [RequestSizeLimit(VoiceUpload.MaxBytes + 64 * 1024)]
    [ProducesResponseType<MessageDto>(201)]
    public async Task<IActionResult> SendVoice(Guid userId, IFormFile? file, [FromForm] int durationMs, [FromForm] string? waveform, CancellationToken ct)
    {
        var ctx = await LoadAsync(ct);
        Adult(ctx, userId);
        await VoiceUpload.EnsureDailyLimitAsync(db, FamilyId, null, ChildId, clock.GetUtcNow(), ct);
        var (bytes, contentType) = await VoiceUpload.ReadAsync(file, durationMs, ct);
        var storageKey = await store.SaveAsync(FamilyId, bytes, ct);
        try
        {
            return await Store(ctx, userId,
                thread => FamilyMessage.FromChild(thread, null, clock.GetUtcNow(), voice: new MessageVoice(storageKey, contentType, durationMs, waveform)), ct);
        }
        catch
        {
            await store.DeleteAsync(storageKey, CancellationToken.None);
            throw;
        }
    }

    [HttpGet("{userId:guid}/messages/{messageId:guid}/voice")]
    public async Task<IActionResult> Voice(Guid userId, Guid messageId, CancellationToken ct)
    {
        var thread = await FindThread(await LoadAsync(ct), userId, ct) ?? throw new NotFoundException("message.not_found", "Message not found.");
        var message = await db.FamilyMessages.AsNoTracking().FirstOrDefaultAsync(m => m.Id == messageId && m.ThreadId == thread.Id, ct);
        return await VoiceUpload.ServeAsync(this, store, message, ct);
    }

    [HttpGet("{userId:guid}/messages/{messageId:guid}/photo")]
    public async Task<IActionResult> Photo(Guid userId, Guid messageId, CancellationToken ct)
    {
        var thread = await FindThread(await LoadAsync(ct), userId, ct) ?? throw new NotFoundException("message.not_found", "Message not found.");
        var message = await db.FamilyMessages.AsNoTracking().FirstOrDefaultAsync(m => m.Id == messageId && m.ThreadId == thread.Id, ct);
        if (message?.PhotoKey is null || await store.ReadAsync(message.PhotoKey, ct) is not { } bytes)
        {
            throw new NotFoundException("message.photo_not_found", "Photo not found.");
        }

        Response.Headers.CacheControl = "private, max-age=31536000, immutable";
        Response.Headers.XContentTypeOptions = "nosniff";
        return File(bytes, message.PhotoContentType ?? "image/jpeg");
    }

    [HttpPost("{userId:guid}/read")]
    public async Task<IActionResult> Read(Guid userId, CancellationToken ct)
    {
        var ctx = await LoadAsync(ct);
        Adult(ctx, userId);
        var key = MessageThread.ChildKey(userId, ChildId);
        var thread = await db.MessageThreads.FirstOrDefaultAsync(t => t.FamilyId == FamilyId && t.Key == key, ct);
        if (thread is not null && await db.FamilyMessages.Where(m => m.ThreadId == thread.Id).MaxAsync(m => (DateTimeOffset?)m.CreatedAt, ct) is { } at)
        {
            thread.MarkChildRead(at);
            await db.SaveChangesAsync(ct);
        }

        return NoContent();
    }

    private async Task<IActionResult> Store(Ctx ctx, Guid userId, Func<MessageThread, FamilyMessage> create, CancellationToken ct)
    {
        var adult = Adult(ctx, userId);
        var thread = await FindThread(ctx, userId, ct) ?? await CreateThread(userId, ct);
        db.Attach(thread);
        var message = create(thread);
        db.FamilyMessages.Add(message);
        await db.SaveChangesAsync(ct);
        var saved = await db.FamilyMessages.AsNoTracking().FirstAsync(m => m.Id == message.Id, ct);
        thread.MarkChildRead(saved.CreatedAt);
        await db.SaveChangesAsync(ct);

        var dto = MessagesController.ToDto(saved, ctx.Names, null);
        await realtime.MessageSentAsync(FamilyId, thread, dto, [adult.UserId]);
        await push.SendAsync(FamilyId, thread, ctx.ChildName, saved, [adult.UserId], null, ct,
            ChatRealtime.ChildChatKey(ChildId));
        return StatusCode(201, dto);
    }

    private sealed record AdultContact(Guid UserId, string Name);

    private sealed record Ctx(List<AdultContact> Adults, Dictionary<Guid, string> Names, string ChildName);

    private async Task<Ctx> LoadAsync(CancellationToken ct)
    {
        var family = await db.Families.AsNoTracking().Include(f => f.Members).Include(f => f.Children).FirstAsync(f => f.Id == FamilyId, ct);
        var now = clock.GetUtcNow();
        var reachable = family.Members.Where(m => family.MayReachChild(m, ChildId, now)).OrderBy(m => !m.IsParent).ThenBy(m => m.CreatedAt).ToList();
        var ids = reachable.Select(m => m.UserId).ToList();
        var users = await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        var adults = reachable.Select(m => new AdultContact(m.UserId, users.GetValueOrDefault(m.UserId, ""))).ToList();
        var childName = family.Children.FirstOrDefault(c => c.Id == ChildId)?.FirstName ?? "";
        var names = adults.ToDictionary(a => a.UserId, a => a.Name);
        names[ChildId] = childName;
        return new Ctx(adults, names, childName);
    }

    private static AdultContact Adult(Ctx ctx, Guid userId) =>
        ctx.Adults.FirstOrDefault(a => a.UserId == userId) ?? throw new NotFoundException("chat.not_found", "Chat not found.");

    private async Task<MessageThread?> FindThread(Ctx ctx, Guid userId, CancellationToken ct)
    {
        Adult(ctx, userId);
        var key = MessageThread.ChildKey(userId, ChildId);
        return await db.MessageThreads.AsNoTracking().FirstOrDefaultAsync(t => t.FamilyId == FamilyId && t.Key == key, ct);
    }

    private async Task<MessageThread> CreateThread(Guid userId, CancellationToken ct)
    {
        var thread = MessageThread.WithChild(FamilyId, userId, ChildId, clock.GetUtcNow());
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
