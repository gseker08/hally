using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Domain.Families;
using Hally.Infrastructure.Ai;
using Hally.Infrastructure.Persistence;
using Hally.Infrastructure.Storage;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Hally.Api.Features.Privacy;

/// <summary>Facts the privacy screen shows. Statements about the AI provider are configuration, because they are
/// only true for some providers and contracts: the app must not claim "never used for training" unless it is.</summary>
public class PrivacyOptions
{
    public const string Section = "Privacy";

    /// <summary>Set to true only when the configured AI provider contractually does not train on API data
    /// (and, ideally, has zero data retention). The app then shows "never used to train AI models".</summary>
    public bool AiProviderNoTraining { get; set; }

    /// <summary>Shown as the AI provider name on the privacy screen, e.g. "OpenAI". Empty = not shown.</summary>
    public string AiProviderName { get; set; } = string.Empty;

    public string ContactEmail { get; set; } = string.Empty;
    public string PolicyUrl { get; set; } = string.Empty;
}

public record PrivacyInfoDto(
    bool AiConfigured,
    bool AiProviderNoTraining,
    string? AiProviderName,
    int OriginalsRetentionDays,
    string? ContactEmail,
    string? PolicyUrl);

[ApiController]
[Authorize]
public class PrivacyController(
    HallyDbContext db,
    AccountService accounts,
    IOptions<PrivacyOptions> privacy,
    IOptions<StorageOptions> storage,
    IOptions<AiOptions> ai,
    TimeProvider clock) : ControllerBase
{
    private static readonly JsonSerializerOptions ExportJson = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping, // readable Turkish in a file meant for people
        Converters = { new JsonStringEnumConverter() },
    };

    [HttpGet("api/v1/privacy")]
    [AllowAnonymous]
    public PrivacyInfoDto Info()
    {
        var p = privacy.Value;
        return new PrivacyInfoDto(
            ai.Value.IsConfigured,
            p.AiProviderNoTraining,
            string.IsNullOrWhiteSpace(p.AiProviderName) ? null : p.AiProviderName,
            Math.Max(storage.Value.RetentionDays, 1),
            string.IsNullOrWhiteSpace(p.ContactEmail) ? null : p.ContactEmail,
            string.IsNullOrWhiteSpace(p.PolicyUrl) ? null : p.PolicyUrl);
    }

    /// <summary>Everything stored about the caller and the families they belong to, as a JSON file (data portability).
    /// Photos are not included: originals are encrypted and deleted after the retention period; extracted data is.</summary>
    [HttpGet("api/v1/me/export")]
    public async Task<IActionResult> Export(CancellationToken ct)
    {
        var userId = User.UserId();
        var user = await db.Users.AsNoTracking().Include(u => u.Logins).FirstAsync(u => u.Id == userId, ct);
        var familyIds = await db.FamilyMembers.Where(m => m.UserId == userId).Select(m => m.FamilyId).ToListAsync(ct);

        var families = new List<object>();
        foreach (var familyId in familyIds)
        {
            var family = await db.Families.AsNoTracking().Include(f => f.Members).Include(f => f.Children).FirstAsync(f => f.Id == familyId, ct);
            var memberIds = family.Members.Select(m => m.UserId).ToList();
            var names = await db.Users.AsNoTracking().Where(u => memberIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);

            // The file holds what this person can see in the app, not more: a caregiver or relative gets their children,
            // their tasks and those children's events, and nothing of the family once their access has ended.
            var member = family.Members.First(m => m.UserId == userId);
            var access = FamilyAccessInfo.For(member);
            var open = member.HasAccess(clock.GetUtcNow());
            var parent = access.IsParent;
            var tasks = !open ? [] : (await db.Tasks.AsNoTracking().Where(t => t.FamilyId == familyId).OrderBy(t => t.CreatedAt).ToListAsync(ct))
                .Where(t => access.SeesTask(t.ChildIds, t.AssigneeUserId, userId, t.CreatedByUserId)).ToList();
            var events = !open ? [] : (await db.Events.AsNoTracking().Where(e => e.FamilyId == familyId).OrderBy(e => e.StartsAt).ToListAsync(ct))
                .Where(e => access.SeesTagged(e.ChildIds)).ToList();
            families.Add(new
            {
                family.Id,
                family.Name,
                family.TimeZoneId,
                family.CreatedAt,
                Members = family.Members.Select(m => new { Name = names.GetValueOrDefault(m.UserId), m.Role, Me = m.UserId == userId }),
                Children = family.Children.Where(c => open && access.SeesChild(c.Id)).Select(c => new { c.FirstName, c.BirthYear }),
                Tasks = tasks.Select(t => new { t.Title, t.Notes, t.DueAt, t.AllDay, t.State, t.CreatedAt, t.CompletedAt, AssignedToMe = t.AssigneeUserId == userId }),
                Events = events.Select(e => new { e.Title, e.StartsAt, e.EndsAt, e.AllDay, e.Location, e.CreatedAt }),
                Reminders = await db.Reminders.AsNoTracking()
                    .Where(r => r.FamilyId == familyId && (r.RecipientUserId == userId || r.CreatedByUserId == userId || (parent && r.RecipientUserId == null)))
                    .OrderBy(r => r.FireAt)
                    .Select(r => new { r.Target, r.FireAt, r.Status, ForEveryone = r.RecipientUserId == null })
                    .ToListAsync(ct),
                Captures = await db.Captures.AsNoTracking().Where(c => c.FamilyId == familyId && (parent || c.CreatedByUserId == userId)).OrderBy(c => c.CreatedAt)
                    .Select(c => new { c.Source, c.Text, c.Summary, c.Status, c.CreatedAt, ByMe = c.CreatedByUserId == userId, OriginalStored = c.StorageKey != null })
                    .ToListAsync(ct),
                HelperLinks = await db.ShareLinks.AsNoTracking().Where(l => l.FamilyId == familyId && (parent || l.CreatedByUserId == userId)).OrderBy(l => l.CreatedAt)
                    .Select(l => new { l.Kind, l.Day, l.CreatedAt, l.ExpiresAt, l.RevokedAt, l.OpenCount })
                    .ToListAsync(ct),
                MySharedCalendarEvents = await db.ExternalEvents.AsNoTracking().Where(x => x.FamilyId == familyId && x.OwnerUserId == userId).OrderBy(x => x.StartsAt)
                    .Select(x => new { x.Provider, x.CalendarName, x.Title, x.BusyOnly, x.StartsAt, x.EndsAt, x.AllDay, x.SyncedAt })
                    .ToListAsync(ct),
                MyCalendarFeed = await db.CalendarFeeds.AsNoTracking().Where(x => x.FamilyId == familyId && x.UserId == userId)
                    .Select(x => new { x.CreatedAt, x.LastFetchedAt, x.FetchCount }).FirstOrDefaultAsync(ct),
                MyLocationSharing = await db.LocationShares.AsNoTracking()
                    .Where(s => s.FamilyId == familyId && s.Kind == Hally.Domain.Location.LocationSubject.Member && s.SubjectId == userId)
                    .Select(s => new { s.Enabled, s.Until, s.Latitude, s.Longitude, s.AccuracyMeters, s.BatteryPercent, s.PositionAt }).FirstOrDefaultAsync(ct),
                Places = await db.Places.AsNoTracking().Where(p => p.FamilyId == familyId && open).OrderBy(p => p.CreatedAt)
                    .Select(p => new { p.Name, p.Emoji, p.Latitude, p.Longitude, p.RadiusMeters }).ToListAsync(ct),
                MyPlaceVisits = await db.PlaceVisits.AsNoTracking()
                    .Where(v => v.FamilyId == familyId && v.Kind == Hally.Domain.Location.LocationSubject.Member && v.SubjectId == userId).OrderBy(v => v.At)
                    .Join(db.Places, v => v.PlaceId, p => p.Id, (v, p) => new { Place = p.Name, v.Transition, v.At }).ToListAsync(ct),
                Subscription = await db.Subscriptions.AsNoTracking().Where(s => s.FamilyId == familyId && parent)
                    .Select(s => new { s.Source, s.ProductId, s.StartedAt, s.ExpiresAt, s.WillRenew })
                    .FirstOrDefaultAsync(ct),
            });
        }

        var parentOf = await db.FamilyMembers.AsNoTracking().Where(m => m.UserId == userId && m.Role != FamilyRole.Caregiver)
            .Select(m => m.FamilyId).ToArrayAsync(ct);
        var fullFamilies = new Dictionary<Guid, Dictionary<string, List<JsonElement>>>();
        foreach (var familyId in parentOf)
        {
            fullFamilies[familyId] = await FullExport.FamilyAsync(db, familyId, userId, ct);
        }

        var conversations = await db.Conversations.AsNoTracking().Where(c => c.UserId == userId).OrderBy(c => c.CreatedAt).ToListAsync(ct);
        var conversationIds = conversations.Select(c => c.Id).ToList();
        var messages = await db.ChatMessages.AsNoTracking().Where(m => conversationIds.Contains(m.ConversationId)).OrderBy(m => m.CreatedAt)
            .Select(m => new { m.ConversationId, m.Role, m.Content, m.CreatedAt }).ToListAsync(ct);

        var export = new
        {
            ExportedAt = clock.GetUtcNow(),
            Profile = new
            {
                user.DisplayName,
                user.Email,
                user.Locale,
                user.CreatedAt,
                user.EveningPrepEnabled,
                user.EveningPrepHour,
                SignInWith = user.Logins.Select(l => l.Provider),
            },
            Families = families,
            AssistantConversations = conversations.Select(c => new
            {
                c.Title,
                c.CreatedAt,
                Messages = messages.Where(m => m.ConversationId == c.Id).Select(m => new { m.Role, m.Content, m.CreatedAt }),
            }),
            // Messages this person wrote to other adults (family chat and direct chats).
            SentMessages = await db.FamilyMessages.AsNoTracking().Where(m => m.SenderUserId == userId).OrderBy(m => m.CreatedAt)
                .Join(db.MessageThreads, m => m.ThreadId, t => t.Id, (m, t) => new { Chat = t.Kind.ToString(), m.Body, HasPhoto = m.PhotoKey != null, VoiceSeconds = m.VoiceKey != null ? (m.VoiceDurationMs ?? 0) / 1000 : (int?)null, m.VoiceTranscript, m.CreatedAt })
                .ToListAsync(ct),
            Notifications = await db.Notifications.AsNoTracking().Where(n => n.UserId == userId).OrderBy(n => n.CreatedAt)
                .Select(n => new { n.Kind, n.Title, n.Body, n.CreatedAt, n.ReadAt }).ToListAsync(ct),
            Devices = await db.Devices.AsNoTracking().Where(d => d.UserId == userId).Select(d => new { d.Platform, d.LastSeenAt }).ToListAsync(ct),
            // Consents this person gave or withdrew (AI service, health records of a child or relative).
            Consents = await db.ConsentRecords.AsNoTracking().Where(r => r.UserId == userId).OrderBy(r => r.CreatedAt)
                .Select(r => new { r.Kind, r.Action, r.ChildId, r.Mode, r.TextVersion, r.CreatedAt }).ToListAsync(ct),
            AiConsentAt = user.AiConsentAt,
            // Every stored row, table by table: whole families where this person is a parent, and everywhere else
            // the rows that name them. Secrets (tokens, PINs, keys) are left out.
            AllData = new
            {
                Families = fullFamilies,
                Mine = await FullExport.PersonalAsync(db, userId, parentOf, ct),
            },
        };

        Response.Headers.CacheControl = "private, no-store";
        var bytes = JsonSerializer.SerializeToUtf8Bytes(export, ExportJson);
        return File(bytes, "application/json", $"hally-export-{clock.GetUtcNow():yyyy-MM-dd}.json");
    }

    /// <summary>Leaves a family. The last adult leaving deletes the family and everything in it.</summary>
    [CaregiverAllowed]
    [HttpPost("api/v1/families/{familyId:guid}/leave")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<IActionResult> Leave(Guid familyId, CancellationToken ct)
    {
        await accounts.LeaveFamilyAsync(User.UserId(), familyId, ct);
        return NoContent();
    }

    /// <summary>Deletes the account. <c>confirm=true</c> guards against accidental calls; the app also asks twice.
    /// A store subscription is not cancelled by this: the store owns billing, and the app says so before deleting.</summary>
    [HttpDelete("api/v1/me")]
    public async Task<IActionResult> Delete([FromQuery] bool confirm, CancellationToken ct)
    {
        if (!confirm)
        {
            return Problem(statusCode: 400, title: "Pass confirm=true to delete the account.", type: "https://hally.app/problems/account.confirm_required");
        }

        await accounts.DeleteAccountAsync(User.UserId(), ct);
        return NoContent();
    }
}
