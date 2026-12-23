using Hally.Api.Features.Notifications;
using Hally.Domain.ChildMode;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.ChildMode;

/// <summary>
/// Every half hour in the daytime: a child's device whose lock ran this week but that has been quiet gets a silent push
/// (an iPad only reports while it is used, so quiet alone means nothing; the push makes it answer). The parents hear
/// about it when the push service says Hally is no longer on the device, or when nothing answered for
/// <see cref="Silence"/>. The server can't tell a device that is off from one without internet, so the text says both.
/// </summary>
public class ChildSilenceJob(HallyDbContext db, IPushSender push, NotificationPublisher publisher, TimeProvider clock, ILogger<ChildSilenceJob> logger)
{
    public static readonly TimeSpan Silence = TimeSpan.FromHours(3);
    private static readonly TimeSpan Quiet = TimeSpan.FromMinutes(30);

    /// <summary>Asked from 7, so a device that slept all night has three hours to answer before the first notice at 10.</summary>
    private const int AskFromHour = 7;
    private const int TellFromHour = 10;
    private const int UntilHour = 21;

    public async Task<int> RunAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var quietBefore = now - Quiet;
        var week = DateOnly.FromDateTime(now.UtcDateTime).AddDays(-7);
        var children = await db.Children.AsNoTracking()
            .Where(c => c.Kind == CareKind.Child && c.PausedAt == null
                && db.ChildDevices.Any(d => d.ChildId == c.Id && d.RevokedAt == null && d.LastSeenAt < quietBefore)
                && db.ScreenUsages.Any(u => u.ChildId == c.Id && u.Day >= week))
            .Select(c => new { c.Id, c.FamilyId, c.FirstName, Tz = db.Families.Where(f => f.Id == c.FamilyId).Select(f => f.TimeZoneId).First() })
            .ToListAsync(ct);
        var added = 0;
        foreach (var child in children)
        {
            var hour = TimeZoneInfo.ConvertTime(now, TimeZoneInfo.FindSystemTimeZoneById(child.Tz)).Hour;
            if (hour is < AskFromHour or >= UntilHour)
            {
                continue;
            }

            try
            {
                added += await CheckAsync(child.FamilyId, child.Id, child.FirstName, hour >= TellFromHour, now, ct);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                logger.LogWarning(ex, "Child device check failed");
            }
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return added;
    }

    private async Task<int> CheckAsync(Guid familyId, Guid childId, string name, bool tell, DateTimeOffset now, CancellationToken ct)
    {
        var devices = await db.ChildDevices.Where(d => d.ChildId == childId && d.RevokedAt == null).ToListAsync(ct);
        var added = 0;
        var asked = devices.Where(d => d.PushToken != null && now - d.LastSeenAt > Quiet).ToList();
        if (asked.Count > 0)
        {
            var data = new Dictionary<string, string> { ["kind"] = "ChildScreen", ["familyId"] = familyId.ToString(), ["targetId"] = childId.ToString() };
            var dead = await push.SendAsync(asked.Select(d => d.PushToken!).ToList(), new PushMessage("", "", data, Silent: true), ct);
            foreach (var device in asked.Where(d => dead.Contains(d.PushToken!)))
            {
                device.SetPushToken(null);
                // Set up again since (a parent reinstalled Hally or the child got a new tablet): the old entry is just stale.
                if (!devices.Any(d => d.CreatedAt > device.LastSeenAt))
                {
                    added += await TellAsync(familyId, childId, "child.removed", [("name", name)], GoneKey(device), ct);
                }
            }
        }

        var last = devices.MaxBy(d => d.LastSeenAt)!;
        var gone = GoneKey(last);
        if (added > 0 || !tell || now - last.LastSeenAt < Silence || await db.Notifications.AnyAsync(n => n.DedupKey.StartsWith(gone), ct))
        {
            return added;
        }

        // Once per silence: the key moves only when the device is heard again.
        return await TellAsync(familyId, childId, "child.silent",
            [("name", name), ("hours", (int)(now - last.LastSeenAt).TotalHours)], $"silent:{childId:N}:{last.LastSeenAt.ToUnixTimeSeconds()}", ct);
    }

    private static string GoneKey(ChildDevice device) => $"gone:{device.Id:N}";

    private async Task<int> TellAsync(Guid familyId, Guid childId, string text, (string, object)[] args, string key, CancellationToken ct)
    {
        var parents = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver)
            .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct);
        var added = 0;
        foreach (var p in parents)
        {
            var lang = Locales.Normalize(p.Locale);
            if (await publisher.AddAsync(p.Id, familyId, NotificationKind.ChildDeviceSilent,
                    Texts.Get(lang, $"{text}.title", args), Texts.Get(lang, $"{text}.body", args), null, childId, $"{key}:{p.Id:N}", ct))
            {
                added++;
            }
        }

        return added;
    }
}
