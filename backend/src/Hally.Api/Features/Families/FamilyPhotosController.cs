using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Messages;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Infrastructure.Persistence;
using Hally.Infrastructure.Storage;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Families;

/// <summary>Relative URLs of family and member photos. They carry the photo's version, so a cached copy never goes stale.</summary>
public static class PhotoUrls
{
    public static string? Family(Family f) =>
        f.PhotoUpdatedAt is { } at ? $"/api/v1/families/{f.Id}/photo?v={at.ToUnixTimeMilliseconds()}" : null;

    public static string? Member(Guid familyId, Guid userId, DateTimeOffset? updatedAt) =>
        updatedAt is { } at ? $"/api/v1/families/{familyId}/members/{userId}/photo?v={at.ToUnixTimeMilliseconds()}" : null;
}

/// <param name="PhotoUrl">Relative URL of the photo, or null for none.</param>
public record PhotoDto(string? PhotoUrl);

/// <summary>The family's profile photo (parents set it) and each adult member's own photo. Stored encrypted like child
/// and chat photos; only members of the family can read them, and someone holding a pending invitation can see the
/// family photo of the family they are invited to.</summary>
[ApiController]
[Authorize]
public class FamilyPhotosController(HallyDbContext db, IDocumentStore store, TimeProvider clock, ILogger<FamilyPhotosController> logger)
    : ControllerBase
{
    /// <summary>Sets or replaces the family photo (JPEG, PNG, WebP or HEIC, up to 5 MB). Parents only.</summary>
    [HttpPut("api/v1/families/{familyId:guid}/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    [RequestSizeLimit(FamiliesController.MaxChildPhotoBytes + 64 * 1024)]
    public async Task<ActionResult<PhotoDto>> SetFamilyPhoto(Guid familyId, IFormFile? file, CancellationToken ct)
    {
        var family = await db.Families.FirstAsync(f => f.Id == familyId, ct);
        await SaveAsync(familyId, file, (key, type) => family.SetPhoto(key, type, clock.GetUtcNow()), ct);
        return new PhotoDto(PhotoUrls.Family(family));
    }

    [CaregiverAllowed]
    [HttpGet("api/v1/families/{familyId:guid}/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<IActionResult> FamilyPhoto(Guid familyId, CancellationToken ct)
    {
        var photo = await db.Families.AsNoTracking().Where(f => f.Id == familyId)
            .Select(f => new { f.PhotoKey, f.PhotoContentType }).FirstOrDefaultAsync(ct);
        return await ServeAsync(photo?.PhotoKey, photo?.PhotoContentType, ct);
    }

    /// <summary>Removes the family photo; the app shows the Hally mark again. Parents only.</summary>
    [HttpDelete("api/v1/families/{familyId:guid}/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<PhotoDto>> DeleteFamilyPhoto(Guid familyId, CancellationToken ct)
    {
        var family = await db.Families.FirstAsync(f => f.Id == familyId, ct);
        var old = family.RemovePhoto();
        await db.SaveChangesAsync(ct);
        await DeleteFileAsync(old);
        return new PhotoDto(null);
    }

    /// <summary>Sets the signed-in member's own photo in this family. Every adult can, caregivers and relatives too.</summary>
    [CaregiverAllowed]
    [HttpPut("api/v1/families/{familyId:guid}/members/me/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    [RequestSizeLimit(FamiliesController.MaxChildPhotoBytes + 64 * 1024)]
    public async Task<ActionResult<PhotoDto>> SetMyPhoto(Guid familyId, IFormFile? file, CancellationToken ct)
    {
        var member = await Me(familyId, ct);
        await SaveAsync(familyId, file, (key, type) => member.SetPhoto(key, type, clock.GetUtcNow()), ct);
        return new PhotoDto(PhotoUrls.Member(familyId, member.UserId, member.PhotoUpdatedAt));
    }

    [CaregiverAllowed]
    [HttpDelete("api/v1/families/{familyId:guid}/members/me/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<PhotoDto>> DeleteMyPhoto(Guid familyId, CancellationToken ct)
    {
        var member = await Me(familyId, ct);
        var old = member.RemovePhoto();
        await db.SaveChangesAsync(ct);
        await DeleteFileAsync(old);
        return new PhotoDto(null);
    }

    /// <summary>A parent sets the photo of a caregiver or family member ("Aile üyesi") from that person's page, for
    /// someone who has not added one themselves. Parents only; another parent's photo stays theirs to choose.</summary>
    [HttpPut("api/v1/families/{familyId:guid}/members/{userId:guid}/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    [RequestSizeLimit(FamiliesController.MaxChildPhotoBytes + 64 * 1024)]
    public async Task<ActionResult<PhotoDto>> SetMemberPhoto(Guid familyId, Guid userId, IFormFile? file, CancellationToken ct)
    {
        var member = await HelperAsync(familyId, userId, ct);
        await SaveAsync(familyId, file, (key, type) => member.SetPhoto(key, type, clock.GetUtcNow()), ct);
        return new PhotoDto(PhotoUrls.Member(familyId, member.UserId, member.PhotoUpdatedAt));
    }

    /// <summary>Removes a caregiver's or family member's photo. Parents only.</summary>
    [HttpDelete("api/v1/families/{familyId:guid}/members/{userId:guid}/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<ActionResult<PhotoDto>> DeleteMemberPhoto(Guid familyId, Guid userId, CancellationToken ct)
    {
        var member = await HelperAsync(familyId, userId, ct);
        var old = member.RemovePhoto();
        await db.SaveChangesAsync(ct);
        await DeleteFileAsync(old);
        return new PhotoDto(null);
    }

    [CaregiverAllowed]
    [HttpGet("api/v1/families/{familyId:guid}/members/{userId:guid}/photo")]
    [Authorize(Policy = Policies.FamilyMember)]
    public async Task<IActionResult> MemberPhoto(Guid familyId, Guid userId, CancellationToken ct)
    {
        var photo = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.UserId == userId)
            .Select(m => new { m.PhotoKey, m.PhotoContentType }).FirstOrDefaultAsync(ct);
        return await ServeAsync(photo?.PhotoKey, photo?.PhotoContentType, ct);
    }

    /// <summary>The family photo for the invite screen, so the invited person recognises the family. Only while the
    /// invitation is still pending; the token is the secret, like the invitation preview.</summary>
    [AllowAnonymous]
    [HttpGet("api/v1/invitations/{token}/photo")]
    public async Task<IActionResult> InvitationPhoto(string token, CancellationToken ct)
    {
        var hash = Crypto.Sha256(token);
        var invitation = await db.Invitations.AsNoTracking().Include(i => i.Family).FirstOrDefaultAsync(i => i.TokenHash == hash, ct);
        if (invitation?.Family is not { } family || invitation.StatusAt(clock.GetUtcNow()) != InvitationStatus.Pending)
        {
            throw new NotFoundException("family.photo_not_found", "Photo not found.");
        }

        // Short cache: the family can change or remove the photo while the invitation waits.
        return await ServeAsync(family.PhotoKey, family.PhotoContentType, ct, "private, max-age=300");
    }

    private async Task<FamilyMember> Me(Guid familyId, CancellationToken ct)
    {
        var me = User.UserId();
        return await db.FamilyMembers.FirstOrDefaultAsync(m => m.FamilyId == familyId && m.UserId == me, ct)
               ?? throw new NotFoundException("member.not_found", "Member not found.");
    }

    /// <summary>A caregiver or family member in this family; parents are refused (their photo is their own).</summary>
    private async Task<FamilyMember> HelperAsync(Guid familyId, Guid userId, CancellationToken ct)
    {
        var member = await db.FamilyMembers.FirstOrDefaultAsync(m => m.FamilyId == familyId && m.UserId == userId, ct)
                     ?? throw new NotFoundException("member.not_found", "Member not found.");
        if (member.Role != FamilyRole.Caregiver)
        {
            throw new ForbiddenException("member.photo_own", "Parents choose their own photo.");
        }

        return member;
    }

    private async Task SaveAsync(Guid familyId, IFormFile? file, Func<string, string, string?> set, CancellationToken ct)
    {
        if (file is null || file.Length == 0 || file.Length > FamiliesController.MaxChildPhotoBytes)
        {
            throw new DomainException("photo.invalid", "Send a JPEG, PNG, WebP or HEIC photo up to 5 MB.");
        }

        using var ms = new MemoryStream();
        await file.CopyToAsync(ms, ct);
        var bytes = ms.ToArray();
        // Trust the bytes, not the declared type: the photo is served back with this content type.
        var contentType = PhotoFormat.Detect(bytes)
                          ?? throw new DomainException("photo.invalid", "Send a JPEG, PNG, WebP or HEIC photo up to 5 MB.");

        var key = await store.SaveAsync(familyId, bytes, ct);
        string? old;
        try
        {
            old = set(key, contentType);
            await db.SaveChangesAsync(ct);
        }
        catch
        {
            await store.DeleteAsync(key, CancellationToken.None);
            throw;
        }

        await DeleteFileAsync(old);
    }

    private async Task<IActionResult> ServeAsync(string? key, string? contentType, CancellationToken ct,
        string cache = "private, max-age=31536000, immutable")
    {
        if (key is null || await store.ReadAsync(key, ct) is not { } bytes)
        {
            throw new NotFoundException("photo.not_found", "Photo not found.");
        }

        Response.Headers.CacheControl = cache;
        Response.Headers.XContentTypeOptions = "nosniff";
        return File(bytes, contentType ?? "image/jpeg");
    }

    private async Task DeleteFileAsync(string? key)
    {
        if (key is null)
        {
            return;
        }

        try
        {
            await store.DeleteAsync(key, CancellationToken.None);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // The row no longer points at it. Log it so an operator can remove the leftover encrypted file.
            logger.LogWarning(ex, "Could not delete a replaced photo");
        }
    }
}
