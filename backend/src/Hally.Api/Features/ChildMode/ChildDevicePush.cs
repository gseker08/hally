using Hally.Api.Features.Notifications;
using Hally.Api.Features.ScreenTime;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.ChildMode;

/// <summary>
/// Pushes to a child's own paired phones or tablets (child mode registers its FCM token at
/// <c>PUT /api/v1/child/push-token</c>). A child's device speaks the family's language: the first parent's.
/// Every push carries a kind (<c>ChildScreen</c> unless told otherwise) so an open app refreshes. Best effort.
/// </summary>
public class ChildDevicePush(HallyDbContext db, IPushSender push, ILogger<ChildDevicePush> logger)
{
    public async Task SendAsync(Guid familyId, Guid childId, Func<string, (string Title, string Body)> text, CancellationToken ct,
        string kind = "ChildScreen", IReadOnlyDictionary<string, string>? extra = null)
    {
        try
        {
            var tokens = await db.ChildDevices.AsNoTracking()
                .Where(d => d.ChildId == childId && d.FamilyId == familyId && d.RevokedAt == null && d.PushToken != null)
                .Select(d => d.PushToken!).ToListAsync(ct);
            if (tokens.Count == 0)
            {
                return;
            }

            var locale = Locales.Normalize(await db.FamilyMembers.AsNoTracking()
                .Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver).OrderBy(m => m.CreatedAt)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => u.Locale).FirstOrDefaultAsync(ct));
            var (title, body) = text(locale);
            var data = new Dictionary<string, string> { ["kind"] = kind, ["familyId"] = familyId.ToString(), ["targetId"] = childId.ToString() };
            foreach (var (k, v) in extra ?? new Dictionary<string, string>())
            {
                data[k] = v;
            }

            var bad = await push.SendAsync(tokens, new PushMessage(title, body, data), ct);
            if (bad.Count > 0)
            {
                await db.ChildDevices.Where(d => bad.Contains(d.PushToken!)).ExecuteUpdateAsync(s => s.SetProperty(d => d.PushToken, (string?)null), ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Child device push failed");
        }
    }

    /// <summary>A parent set, changed or removed the child's daily screen time.</summary>
    public async Task GoalChangedAsync(Guid familyId, Guid childId, Guid parentId, int? goalMinutes, int? leftMinutes, CancellationToken ct)
    {
        var parent = await ParentNameAsync(parentId, ct);
        await SendAsync(familyId, childId, lang =>
        {
            var title = Texts.Get(lang, "child.screen.changed.title");
            if (goalMinutes is not { } goal)
            {
                return (title, Texts.Get(lang, "child.screen.changed.none", ("parent", parent)));
            }

            var body = Texts.Get(lang, "child.screen.changed.body", ("parent", parent), ("goal", ScreenTimeTexts.Duration(lang, goal)));
            if (leftMinutes is { } left)
            {
                body += " " + (left > 0
                    ? Texts.Get(lang, "child.screen.left", ("left", ScreenTimeTexts.Duration(lang, left)))
                    : Texts.Get(lang, "child.screen.none.left"));
            }

            return (title, body);
        }, ct);
    }

    /// <summary>A parent gave extra minutes for today.</summary>
    public async Task BonusGivenAsync(Guid familyId, Guid childId, Guid parentId, int minutes, CancellationToken ct)
    {
        var parent = await ParentNameAsync(parentId, ct);
        await SendAsync(familyId, childId, lang =>
        {
            var duration = ScreenTimeTexts.Duration(lang, minutes);
            return (Texts.Get(lang, "child.screen.bonus.title", ("minutes", duration)),
                Texts.Get(lang, "child.screen.bonus.body", ("parent", parent), ("minutes", duration)));
        }, ct);
    }

    private async Task<string> ParentNameAsync(Guid userId, CancellationToken ct) =>
        await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => u.DisplayName).FirstOrDefaultAsync(ct) ?? "";
}
