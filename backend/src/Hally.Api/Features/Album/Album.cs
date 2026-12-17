using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Messages;
using Hally.Domain.Messaging;
using Hally.Infrastructure.Persistence;
using Hally.Infrastructure.Storage;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Album;

/// <param name="ChatKey">The caller's key for the chat the photo came from ("family" or the other adult's id); null when it
/// came from a direct chat the caller is not in, so "Sohbette gör" is hidden.</param>
/// <param name="FromFamilyChat">True for a family-chat photo, false for one added from a direct chat.</param>
/// <param name="CanRemove">The caller may take it out of the album: a parent, the sender, or whoever added it.</param>
public record AlbumPhotoDto(
    Guid Id,
    Guid MessageId,
    string? ChatKey,
    bool FromFamilyChat,
    Guid? SenderUserId,
    string? SenderName,
    string Caption,
    DateTimeOffset TakenAt,
    bool Favorite,
    IReadOnlyList<Guid> ChildIds,
    bool CanRemove);

public record AddToAlbumRequest(Guid MessageId);

/// <summary>Any field left null stays as it is.</summary>
public record UpdateAlbumPhotoRequest(bool? Favorite, IReadOnlyList<Guid>? ChildIds);

public class UpdateAlbumPhotoRequestValidator : AbstractValidator<UpdateAlbumPhotoRequest>
{
    public UpdateAlbumPhotoRequestValidator()
    {
        RuleFor(x => x.ChildIds!.Count).LessThanOrEqualTo(AlbumPhoto.MaxChildren).When(x => x.ChildIds is not null);
    }
}

/// <summary>
/// Aile albümü: one shared gallery of the family's chat photos, for everyone who is in the family chat (parents,
/// caregivers, relatives). There is no child-phone endpoint, so child mode never shows it. Photos are not copied: the
/// album points at the chat message and serves its encrypted photo.
/// </summary>
public class AlbumService(HallyDbContext db, IDocumentStore store, Billing.EntitlementService entitlements, TimeProvider clock)
{
    public const int MaxList = 2000;

    public async Task<IReadOnlyList<AlbumPhotoDto>> ListAsync(Guid familyId, Guid callerId, FamilyAccessInfo access, Guid? childId, bool favorites,
        CancellationToken ct)
    {
        await SyncFamilyChatAsync(familyId, ct);
        var query = db.AlbumPhotos.AsNoTracking().Where(p => p.FamilyId == familyId && !p.Removed);
        if (childId is { } c)
        {
            query = query.Where(p => p.ChildIds.Contains(c));
        }

        if (favorites)
        {
            query = query.Where(p => p.Favorite);
        }

        var rows = (await query
            .OrderByDescending(p => p.TakenAt).ThenByDescending(p => p.Id)
            .Take(MaxList)
            .Join(db.FamilyMessages, p => p.MessageId, m => m.Id, (p, m) => new { Photo = p, Message = m })
            .Join(db.MessageThreads, x => x.Message.ThreadId, t => t.Id, (x, t) => new { x.Photo, x.Message, Thread = t })
            .ToListAsync(ct))
            .Select(x => new Row(x.Photo, x.Message, x.Thread))
            .OrderByDescending(x => x.Photo.TakenAt).ThenByDescending(x => x.Photo.Id)
            .ToList();
        var names = await Names(familyId, ct);
        return rows.Select(r => Dto(r, callerId, access, names)).ToList();
    }

    /// <summary>"Albüme ekle" on a direct-chat photo (or bringing back one taken out of the album).</summary>
    public async Task<AlbumPhotoDto> AddAsync(Guid familyId, Guid messageId, Guid callerId, FamilyAccessInfo access, CancellationToken ct)
    {
        var message = await db.FamilyMessages.AsNoTracking().FirstOrDefaultAsync(m => m.Id == messageId && m.FamilyId == familyId, ct)
                      ?? throw new NotFoundException("message.not_found", "Message not found.");
        var thread = await db.MessageThreads.AsNoTracking().FirstAsync(t => t.Id == message.ThreadId, ct);
        if (!thread.Includes(callerId))
        {
            throw new NotFoundException("message.not_found", "Message not found.");
        }

        var now = clock.GetUtcNow();
        var photo = await db.AlbumPhotos.FirstOrDefaultAsync(p => p.MessageId == messageId, ct);
        if (photo is null || photo.Removed)
        {
            await entitlements.EnsureCanAddAlbumPhotoAsync(familyId, ct);
        }

        if (photo is null)
        {
            photo = new AlbumPhoto(message, callerId, now);
            db.AlbumPhotos.Add(photo);
        }
        else
        {
            photo.Restore(callerId, now);
        }

        await db.SaveChangesAsync(ct);
        return Dto(new Row(photo, message, thread), callerId, access, await Names(familyId, ct));
    }

    public async Task<AlbumPhotoDto> UpdateAsync(Guid familyId, Guid id, UpdateAlbumPhotoRequest request, Guid callerId, FamilyAccessInfo access,
        CancellationToken ct)
    {
        var row = await FindAsync(familyId, id, ct);
        var now = clock.GetUtcNow();
        if (request.Favorite is { } favorite)
        {
            row.Photo.SetFavorite(favorite, now);
        }

        if (request.ChildIds is { } childIds)
        {
            var known = await db.Children.Where(c => c.FamilyId == familyId && childIds.Contains(c.Id)).Select(c => c.Id).ToListAsync(ct);
            if (known.Count != childIds.Distinct().Count())
            {
                throw new NotFoundException("child.not_found", "Child not found.");
            }

            // A caregiver tags only the children they look after, and leaves the tags of the others as they are.
            if (!childIds.All(c => access.SeesChild(c) || row.Photo.ChildIds.Contains(c)))
            {
                throw new NotFoundException("child.not_found", "Child not found.");
            }

            row.Photo.Tag(childIds.Union(row.Photo.ChildIds.Where(c => !access.SeesChild(c))).ToList(), now);
        }

        await db.SaveChangesAsync(ct);
        return Dto(row, callerId, access, await Names(familyId, ct));
    }

    /// <summary>"Albümden çıkar": the chat message and its photo stay.</summary>
    public async Task RemoveAsync(Guid familyId, Guid id, Guid callerId, FamilyAccessInfo access, CancellationToken ct)
    {
        var row = await FindAsync(familyId, id, ct);
        if (!CanRemove(row, callerId, access))
        {
            throw new ForbiddenException("album.not_allowed", "Only a parent, the sender or whoever added the photo can take it out.");
        }

        row.Photo.Remove(clock.GetUtcNow());
        await db.SaveChangesAsync(ct);
    }

    public async Task<(byte[] Bytes, string ContentType)> ReadAsync(Guid familyId, Guid id, CancellationToken ct)
    {
        var row = await FindAsync(familyId, id, ct);
        if (row.Message.PhotoKey is null || await store.ReadAsync(row.Message.PhotoKey, ct) is not { } bytes)
        {
            throw new NotFoundException("album.not_found", "Photo not found.");
        }

        return (bytes, row.Message.PhotoContentType ?? "image/jpeg");
    }

    /// <summary>Puts family-chat photos that are not in the album yet (sent since the last look) into it.</summary>
    private async Task SyncFamilyChatAsync(Guid familyId, CancellationToken ct)
    {
        var missing = await db.FamilyMessages
            .Where(m => m.FamilyId == familyId && m.PhotoKey != null
                        && db.MessageThreads.Any(t => t.Id == m.ThreadId && t.Kind == MessageThreadKind.Family)
                        && !db.AlbumPhotos.Any(p => p.MessageId == m.Id))
            .ToListAsync(ct);
        if (missing.Count == 0)
        {
            return;
        }

        // The free plan keeps the first photos up to its limit; later family-chat photos stay in the chat.
        var limit = (await entitlements.CurrentLimitsAsync(familyId, ct)).AlbumPhotos;
        if (limit > 0)
        {
            var room = limit - await db.AlbumPhotos.CountAsync(p => p.FamilyId == familyId && !p.Removed, ct);
            missing = missing.OrderBy(m => m.CreatedAt).Take(Math.Max(0, room)).ToList();
            if (missing.Count == 0)
            {
                return;
            }
        }

        var now = clock.GetUtcNow();
        foreach (var message in missing)
        {
            db.AlbumPhotos.Add(new AlbumPhoto(message, null, now));
        }

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException ex) when (ex.InnerException is Npgsql.PostgresException { SqlState: "23505" })
        {
            // Two people opened the album at once; the other request added them.
            db.ChangeTracker.Clear();
        }
    }

    private async Task<Row> FindAsync(Guid familyId, Guid id, CancellationToken ct)
    {
        var photo = await db.AlbumPhotos.FirstOrDefaultAsync(p => p.Id == id && p.FamilyId == familyId && !p.Removed, ct)
                    ?? throw new NotFoundException("album.not_found", "Photo not found.");
        var message = await db.FamilyMessages.AsNoTracking().FirstAsync(m => m.Id == photo.MessageId, ct);
        return new Row(photo, message, await db.MessageThreads.AsNoTracking().FirstAsync(t => t.Id == message.ThreadId, ct));
    }

    /// <summary>Adults' and children's names (a child sends photos from their phone in a child chat).</summary>
    private async Task<Dictionary<Guid, string>> Names(Guid familyId, CancellationToken ct)
    {
        var names = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId)
            .Join(db.Users, m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.DisplayName })
            .ToDictionaryAsync(x => x.Id, x => x.DisplayName, ct);
        foreach (var c in await db.Children.AsNoTracking().Where(c => c.FamilyId == familyId).Select(c => new { c.Id, c.FirstName }).ToListAsync(ct))
        {
            names[c.Id] = c.FirstName;
        }

        return names;
    }

    private static bool CanRemove(Row row, Guid callerId, FamilyAccessInfo access) =>
        access.IsParent || row.Message.SenderUserId == callerId || row.Photo.AddedByUserId == callerId;

    private static AlbumPhotoDto Dto(Row r, Guid callerId, FamilyAccessInfo access, Dictionary<Guid, string> names) =>
        new(r.Photo.Id, r.Message.Id, r.Thread.Includes(callerId) ? ChatRealtime.KeyFor(r.Thread, callerId) : null, r.Thread.Kind == MessageThreadKind.Family,
            r.Message.SenderUserId, (r.Message.SenderUserId ?? r.Message.SenderChildId) is { } sender ? names.GetValueOrDefault(sender) : null, r.Message.Body, r.Photo.TakenAt, r.Photo.Favorite, r.Photo.ChildIds,
            CanRemove(r, callerId, access));

    private sealed record Row(AlbumPhoto Photo, FamilyMessage Message, MessageThread Thread);
}

/// <summary>The family album. Everyone in the family chat may use it (caregivers and relatives too).</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[CaregiverAllowed]
[Route("api/v1/families/{familyId:guid}/album")]
public class AlbumController(AlbumService album) : ControllerBase
{
    [HttpGet]
    public Task<IReadOnlyList<AlbumPhotoDto>> List(Guid familyId, [FromQuery] Guid? childId, [FromQuery] bool favorites, CancellationToken ct) =>
        album.ListAsync(familyId, User.UserId(), HttpContext.Access(), childId, favorites, ct);

    [HttpPost]
    public Task<AlbumPhotoDto> Add(Guid familyId, AddToAlbumRequest request, CancellationToken ct) =>
        album.AddAsync(familyId, request.MessageId, User.UserId(), HttpContext.Access(), ct);

    [HttpPut("{id:guid}")]
    public Task<AlbumPhotoDto> Update(Guid familyId, Guid id, UpdateAlbumPhotoRequest request, CancellationToken ct) =>
        album.UpdateAsync(familyId, id, request, User.UserId(), HttpContext.Access(), ct);

    [HttpDelete("{id:guid}")]
    public async Task<IActionResult> Remove(Guid familyId, Guid id, CancellationToken ct)
    {
        await album.RemoveAsync(familyId, id, User.UserId(), HttpContext.Access(), ct);
        return NoContent();
    }

    [HttpGet("{id:guid}/photo")]
    public async Task<IActionResult> Photo(Guid familyId, Guid id, CancellationToken ct)
    {
        var (bytes, contentType) = await album.ReadAsync(familyId, id, ct);
        Response.Headers.CacheControl = "private, max-age=31536000, immutable";
        Response.Headers.XContentTypeOptions = "nosniff";
        return File(bytes, contentType);
    }
}
