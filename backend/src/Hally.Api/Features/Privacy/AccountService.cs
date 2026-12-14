using Hally.Api.Features.Care;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Domain.Planning;
using Hally.Infrastructure.Persistence;
using Hally.Infrastructure.Storage;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Privacy;

/// <summary>Leaving a family and deleting an account (KVKK/GDPR right to erasure).
/// A family the user is alone in is deleted with everything in it, including stored photos.
/// In a shared family the family's plan stays (it belongs to the other adults too), but the user's
/// personal traces go: assignments, personal reminders, pending invitations, open helper links and direct chats.</summary>
public class AccountService(HallyDbContext db, IDocumentStore store, CaregiverDepartures departures, Hally.Api.Auth.LiveAccounts live, TimeProvider clock, ILogger<AccountService> logger)
{
    /// <param name="actorUserId">Who did it (a parent removing a caregiver, or the person leaving); they get no "left" notification.
    /// Null for the end-date job, so every parent hears.</param>
    public async Task LeaveFamilyAsync(Guid userId, Guid familyId, CancellationToken ct, Guid? actorUserId = null)
    {
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        var keys = await LeaveAsync(userId, familyId, ct, actorUserId ?? userId);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        await departures.FlushAsync(ct);
        await DeleteFilesAsync(keys, ct);
    }

    public async Task DeleteAccountAsync(Guid userId, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        var keys = new List<string>();
        var familyIds = await db.FamilyMembers.Where(m => m.UserId == userId).Select(m => m.FamilyId).ToListAsync(ct);
        foreach (var familyId in familyIds)
        {
            keys.AddRange(await LeaveAsync(userId, familyId, ct, userId));
        }

        await db.SaveChangesAsync(ct);

        // Photos and recordings the person sent in family chats that stay (their messages go with the account below).
        keys.AddRange(await db.FamilyMessages.Where(m => m.SenderUserId == userId && m.PhotoKey != null).Select(m => m.PhotoKey!).ToListAsync(ct));
        keys.AddRange(await db.FamilyMessages.Where(m => m.SenderUserId == userId && m.VoiceKey != null).Select(m => m.VoiceKey!).ToListAsync(ct));

        // Notes they wrote for a child stay with the family, without their name.
        await db.CaregiverNotes.Where(n => n.ByUserId == userId)
            .ExecuteUpdateAsync(u => u.SetProperty(n => n.ByUserId, (Guid?)null).SetProperty(n => n.ByName, (string?)null), ct);

        // Analytics keep counts but lose the person.
        await db.AnalyticsEvents.Where(e => e.UserId == userId).ExecuteUpdateAsync(s => s.SetProperty(e => e.UserId, (Guid?)null), ct);
        // Their AI consent log goes with them; health consents they gave stay with the family (the family must still
        // be able to show the consent), without who gave it.
        await db.ConsentRecords.Where(r => r.UserId == userId && r.Kind == Hally.Domain.Privacy.ConsentKind.Ai).ExecuteDeleteAsync(ct);
        await db.ConsentRecords.Where(r => r.UserId == userId).ExecuteUpdateAsync(s => s.SetProperty(r => r.UserId, (Guid?)null), ct);
        await db.Children.Where(c => c.ConsentByUserId == userId).ExecuteUpdateAsync(s => s.SetProperty(c => c.ConsentByUserId, (Guid?)null), ct);
        // Logins, sessions, devices, inbox and own chats are removed by cascade.
        await db.Users.Where(u => u.Id == userId).ExecuteDeleteAsync(ct);
        await tx.CommitAsync(ct);
        live.Forget(userId);
        await departures.FlushAsync(ct);
        await DeleteFilesAsync(keys, ct);
        logger.LogInformation("Account deleted ({Families} families left)", familyIds.Count);
    }

    /// <summary>Returns stored document keys to delete once the transaction commits.</summary>
    private async Task<List<string>> LeaveAsync(Guid userId, Guid familyId, CancellationToken ct, Guid actorUserId)
    {
        var family = await db.Families.Include(f => f.Members).FirstAsync(f => f.Id == familyId, ct);
        // The last parent takes the family with them; caregivers never keep a family on their own.
        if (family.IsLastParent(userId))
        {
            var captures = await db.Captures.AsNoTracking().Where(c => c.FamilyId == familyId && c.StorageKey != null).ToListAsync(ct);
            var keys = captures.SelectMany(c => c.Files).Select(f => f.StorageKey).ToList();
            keys.AddRange(await db.FamilyMessages.Where(m => m.FamilyId == familyId && m.PhotoKey != null).Select(m => m.PhotoKey!).ToListAsync(ct));
            keys.AddRange(await db.FamilyMessages.Where(m => m.FamilyId == familyId && m.VoiceKey != null).Select(m => m.VoiceKey!).ToListAsync(ct));
            keys.AddRange(await db.Children.Where(c => c.FamilyId == familyId && c.PhotoKey != null).Select(c => c.PhotoKey!).ToListAsync(ct));
            keys.AddRange(family.Members.Where(m => m.PhotoKey != null).Select(m => m.PhotoKey!));
            if (family.PhotoKey is { } familyPhoto)
            {
                keys.Add(familyPhoto);
            }

            keys.AddRange(await db.VaultFiles.Where(f => db.VaultDocuments.Any(d => d.Id == f.DocumentId && d.FamilyId == familyId)).Select(f => f.StorageKey).ToListAsync(ct));
            await db.AuditEntries.Where(a => a.FamilyId == familyId).ExecuteDeleteAsync(ct);
            await db.AnalyticsEvents.Where(e => e.FamilyId == familyId).ExecuteUpdateAsync(s => s.SetProperty(e => e.FamilyId, (Guid?)null), ct);
            db.Families.Remove(family); // cascades to tasks, events, captures, proposals, reminders, links, chats, subscription
            return keys;
        }

        var now = clock.GetUtcNow();
        // Their own photo in this family leaves with them.
        var ownPhoto = family.MemberOf(userId)?.PhotoKey;
        // A caregiver's handover is applied (tasks and school runs move as planned) before the generic clean-up below.
        await departures.OnLeaveAsync(family, userId, actorUserId, ct);
        // Saved now so the queries below see the handed-over items as no longer theirs.
        await db.SaveChangesAsync(ct);
        family.RemoveMember(userId);
        foreach (var task in await db.Tasks.Where(t => t.FamilyId == familyId && t.AssigneeUserId == userId && t.State == TaskState.Open).ToListAsync(ct))
        {
            task.Assign(null);
        }

        await db.Reminders.Where(r => r.FamilyId == familyId && r.RecipientUserId == userId && r.Status == ReminderStatus.Scheduled).ExecuteDeleteAsync(ct);
        foreach (var invitation in await db.Invitations.Where(i => i.FamilyId == familyId && i.InvitedByUserId == userId && i.AcceptedAt == null).ToListAsync(ct))
        {
            invitation.Revoke(now);
        }

        foreach (var link in await db.ShareLinks.Where(l => l.FamilyId == familyId && l.CreatedByUserId == userId && l.RevokedAt == null).ToListAsync(ct))
        {
            link.Revoke(now);
        }

        await db.Conversations.Where(c => c.FamilyId == familyId && c.UserId == userId).ExecuteDeleteAsync(ct);
        // Phone calendar events they shared and their subscription link leave with them.
        await db.ExternalEvents.Where(x => x.FamilyId == familyId && x.OwnerUserId == userId).ExecuteDeleteAsync(ct);
        await db.CalendarFeeds.Where(x => x.FamilyId == familyId && x.UserId == userId).ExecuteDeleteAsync(ct);
        // Direct chats with the leaver go (with their messages, photos and recordings); in the family chat their messages stay, shown without a name.
        var photoKeys = await db.FamilyMessages
            .Where(m => m.PhotoKey != null && db.MessageThreads.Any(t => t.Id == m.ThreadId && t.FamilyId == familyId && (t.UserA == userId || t.UserB == userId)))
            .Select(m => m.PhotoKey!).ToListAsync(ct);
        photoKeys.AddRange(await db.FamilyMessages
            .Where(m => m.VoiceKey != null && db.MessageThreads.Any(t => t.Id == m.ThreadId && t.FamilyId == familyId && (t.UserA == userId || t.UserB == userId)))
            .Select(m => m.VoiceKey!).ToListAsync(ct));
        await db.MessageThreads.Where(t => t.FamilyId == familyId && (t.UserA == userId || t.UserB == userId)).ExecuteDeleteAsync(ct);
        await db.MessageReadStates.Where(r => r.UserId == userId && db.MessageThreads.Any(t => t.Id == r.ThreadId && t.FamilyId == familyId)).ExecuteDeleteAsync(ct);
        await db.Notifications.Where(n => n.FamilyId == familyId && n.UserId == userId).ExecuteDeleteAsync(ct);
        // Their own pregnancy goes with them; they stop seeing anyone else's.
        await Expecting.PregnancyService.OnLeaveAsync(db, familyId, userId, ct);
        // Their location and arrive/leave history go; others stop showing it to them.
        await db.LocationShares.Where(s => s.FamilyId == familyId && s.Kind == Hally.Domain.Location.LocationSubject.Member && s.SubjectId == userId).ExecuteDeleteAsync(ct);
        await db.PlaceVisits.Where(v => v.FamilyId == familyId && v.Kind == Hally.Domain.Location.LocationSubject.Member && v.SubjectId == userId).ExecuteDeleteAsync(ct);
        foreach (var share in await db.LocationShares.Where(s => s.FamilyId == familyId && s.VisibleTo.Contains(userId)).ToListAsync(ct))
        {
            share.Set(share.Enabled, share.Until, share.VisibleTo.Where(id => id != userId), now);
        }

        if (ownPhoto is not null)
        {
            photoKeys.Add(ownPhoto);
        }

        return photoKeys;
    }

    private async Task DeleteFilesAsync(IEnumerable<string> keys, CancellationToken ct)
    {
        foreach (var key in keys)
        {
            try
            {
                await store.DeleteAsync(key, ct);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                // The rows are already gone. Log it so an operator can remove the leftover encrypted file.
                logger.LogWarning(ex, "Could not delete a stored document after account deletion");
            }
        }
    }
}
