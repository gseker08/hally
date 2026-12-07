using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Messaging;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Messages;

/// <summary>Pushes a new chat message to the recipients' devices. No inbox entry: the chat list has its own unread count.
/// Best effort, like every push: a failure never fails the send.</summary>
public class MessagePush(HallyDbContext db, IPushSender push, ILogger<MessagePush> logger)
{
    public const int PreviewLength = 140;

    /// <summary>The notification text of a message: its text, "📷 Photo" (or the caption), or "🎤 Voice message 0:12".</summary>
    public static string Preview(FamilyMessage message, string? locale)
    {
        if (message.VoiceKey is not null)
        {
            var seconds = (int)Math.Round((message.VoiceDurationMs ?? 0) / 1000.0);
            return $"🎤 {Texts.Get(locale, "message.voice")} {seconds / 60}:{seconds % 60:00}";
        }

        var text = message.Body.Length > PreviewLength ? message.Body[..PreviewLength] + "…" : message.Body;
        if (message.PhotoKey is null)
        {
            return text;
        }

        return text.Length == 0 ? "📷 " + Texts.Get(locale, "message.photo") : $"📷 {text}";
    }

    public async Task SendAsync(Guid familyId, MessageThread thread, string senderName, FamilyMessage message, IReadOnlyCollection<Guid> recipients,
        Guid? senderId, CancellationToken ct, string? chatKey = null)
    {
        if (recipients.Count == 0)
        {
            return;
        }

        try
        {
            var users = await db.Users.AsNoTracking().Where(u => recipients.Contains(u.Id)).Select(u => new { u.Id, u.Locale }).ToListAsync(ct);
            var devices = await db.Devices.AsNoTracking().Where(d => recipients.Contains(d.UserId)).ToListAsync(ct);
            var first = senderName.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? senderName;
            var invalid = new List<string>();
            foreach (var user in users)
            {
                var tokens = devices.Where(d => d.UserId == user.Id).Select(d => d.Token).ToList();
                if (tokens.Count == 0)
                {
                    continue;
                }

                var preview = Preview(message, user.Locale);
                var title = thread.Kind == MessageThreadKind.Family
                    ? $"{first} · {Texts.Get(user.Locale, "message.familyChat")}"
                    : first;
                // The recipient opens the chat by its own key: the family chat, the sender's id for a direct chat, or the child's key.
                var key = chatKey ?? (thread.Kind == MessageThreadKind.Family ? MessageThread.FamilyKey : senderId.ToString()!);
                var data = new Dictionary<string, string> { ["kind"] = "Message", ["familyId"] = familyId.ToString(), ["chatKey"] = key };
                invalid.AddRange(await push.SendAsync(tokens, new PushMessage(title, preview, data), ct));
            }

            if (invalid.Count > 0)
            {
                await db.Devices.Where(d => invalid.Contains(d.Token)).ExecuteDeleteAsync(ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Message push failed");
        }
    }
}
