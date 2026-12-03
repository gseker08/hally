using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Events;
using Hally.Api.Features.Messages;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Domain.Planning;
using Hally.Domain.Users;
using Hally.Domain.Vault;
using Hally.Infrastructure.Persistence;
using Hally.Infrastructure.Storage;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Vault;

public record VaultFileDto(Guid Id, string ContentType, long Size);

/// <param name="DaysLeft">Days until <paramref name="ExpiresOn"/>; negative once expired.</param>
/// <param name="Expiring">Expired, or expires within 30 days (shown orange).</param>
/// <param name="CaregiverIds">Caregivers the document is open to; parents only (empty for a caregiver).</param>
public record VaultDocumentDto(
    Guid Id,
    string Title,
    VaultCategory Category,
    Guid? ChildId,
    string? Note,
    DateOnly? ExpiresOn,
    int? DaysLeft,
    bool Expiring,
    bool OnHealthCard,
    IReadOnlyList<Guid> CaregiverIds,
    IReadOnlyList<VaultFileDto> Files,
    DateTimeOffset UpdatedAt);

public record VaultDocumentRequest(string Title, VaultCategory Category, Guid? ChildId, string? Note, DateOnly? ExpiresOn, bool OnHealthCard = false);

public record VaultCaregiversRequest(IReadOnlyList<Guid> UserIds);

public class VaultDocumentRequestValidator : AbstractValidator<VaultDocumentRequest>
{
    public VaultDocumentRequestValidator()
    {
        RuleFor(x => x.Title).NotEmpty().MaximumLength(VaultDocument.MaxTitle);
        RuleFor(x => x.Note).MaximumLength(VaultDocument.MaxNote);
        RuleFor(x => x.Category).IsInEnum();
    }
}

/// <summary>
/// Belge kasası: the family's documents, encrypted at rest. Parents see and change everything. A hired caregiver sees
/// only the documents a parent opened to them (and only for children they look after); relatives never see the vault,
/// and there is no child-phone endpoint. Opening a page is written to the audit log.
/// </summary>
public class VaultService(HallyDbContext db, IDocumentStore store, NotificationPublisher publisher, Billing.EntitlementService entitlements, TimeProvider clock)
{
    public const long MaxFileBytes = 15 * 1024 * 1024;

    public async Task<IReadOnlyList<VaultDocumentDto>> ListAsync(Guid familyId, Guid callerId, FamilyAccessInfo access, CancellationToken ct)
    {
        await EnsureNotRelativeAsync(familyId, callerId, access, ct);
        var docs = await db.VaultDocuments.AsNoTracking().Where(d => d.FamilyId == familyId).OrderBy(d => d.Category).ThenBy(d => d.Title).ToListAsync(ct);
        var today = await TodayAsync(familyId, ct);
        return docs.Where(d => Sees(d, callerId, access)).Select(d => Dto(d, today, access.IsParent)).ToList();
    }

    public async Task<VaultDocumentDto> SaveAsync(Guid familyId, Guid? id, VaultDocumentRequest request, Guid callerId, CancellationToken ct)
    {
        if (request.ChildId is { } childId && !await db.Children.AnyAsync(c => c.Id == childId && c.FamilyId == familyId, ct))
        {
            throw new NotFoundException("child.not_found", "Child not found.");
        }

        var now = clock.GetUtcNow();
        VaultDocument doc;
        if (id is { } existing)
        {
            doc = await FindAsync(familyId, existing, ct);
        }
        else
        {
            if (await db.VaultDocuments.CountAsync(d => d.FamilyId == familyId, ct) >= VaultDocument.MaxPerFamily)
            {
                throw new DomainException("vault.too_many", $"A family can keep at most {VaultDocument.MaxPerFamily} documents.");
            }

            await entitlements.EnsureCanAddVaultDocumentAsync(familyId, ct);

            doc = new VaultDocument(familyId, callerId, now);
            db.VaultDocuments.Add(doc);
        }

        doc.Update(request.Title, request.Category, request.ChildId, request.Note, request.ExpiresOn, request.OnHealthCard, now);
        Audit(familyId, callerId, id is null ? "vault.created" : "vault.updated", doc.Id);
        await db.SaveChangesAsync(ct);
        return Dto(doc, await TodayAsync(familyId, ct), true);
    }

    public async Task DeleteAsync(Guid familyId, Guid id, Guid callerId, CancellationToken ct)
    {
        var doc = await FindAsync(familyId, id, ct);
        var keys = doc.Files.Select(f => f.StorageKey).ToList();
        db.VaultDocuments.Remove(doc);
        Audit(familyId, callerId, "vault.deleted", doc.Id);
        await db.SaveChangesAsync(ct);
        foreach (var key in keys)
        {
            await store.DeleteAsync(key, CancellationToken.None);
        }
    }

    /// <summary>Adds a page: a JPEG, PNG, WebP or HEIC photo or a PDF, up to 15 MB. The bytes decide the type.</summary>
    public async Task<VaultDocumentDto> AddFileAsync(Guid familyId, Guid id, byte[] bytes, Guid callerId, CancellationToken ct)
    {
        var doc = await FindAsync(familyId, id, ct);
        if (bytes.Length == 0 || bytes.Length > MaxFileBytes || Detect(bytes) is not { } contentType)
        {
            throw new DomainException("vault.file_invalid", "Add a photo (JPEG, PNG, WebP, HEIC) or a PDF up to 15 MB.");
        }

        if (doc.Files.Count >= VaultDocument.MaxFiles)
        {
            throw new DomainException("vault.too_many_files", $"A document can have at most {VaultDocument.MaxFiles} pages.");
        }

        var key = await store.SaveAsync(familyId, bytes, ct);
        try
        {
            db.VaultFiles.Add(doc.AddFile(key, contentType, bytes.Length, clock.GetUtcNow()));
            Audit(familyId, callerId, "vault.file_added", doc.Id);
            await db.SaveChangesAsync(ct);
        }
        catch
        {
            await store.DeleteAsync(key, CancellationToken.None);
            throw;
        }

        return Dto(doc, await TodayAsync(familyId, ct), true);
    }

    public async Task<VaultDocumentDto> DeleteFileAsync(Guid familyId, Guid id, Guid fileId, Guid callerId, CancellationToken ct)
    {
        var doc = await FindAsync(familyId, id, ct);
        var file = doc.Files.FirstOrDefault(f => f.Id == fileId) ?? throw new NotFoundException("vault.file_not_found", "Page not found.");
        doc.Files.Remove(file);
        db.VaultFiles.Remove(file);
        Audit(familyId, callerId, "vault.file_deleted", doc.Id);
        await db.SaveChangesAsync(ct);
        await store.DeleteAsync(file.StorageKey, CancellationToken.None);
        return Dto(doc, await TodayAsync(familyId, ct), true);
    }

    /// <summary>Opens the document to these hired caregivers (an empty list closes it again). Relatives cannot be chosen.</summary>
    public async Task<VaultDocumentDto> SetCaregiversAsync(Guid familyId, Guid id, IReadOnlyList<Guid> userIds, Guid callerId, CancellationToken ct)
    {
        var doc = await FindAsync(familyId, id, ct);
        var ids = userIds.Distinct().ToList();
        var hired = await db.FamilyMembers.AsNoTracking()
            .Where(m => m.FamilyId == familyId && ids.Contains(m.UserId) && m.Role == FamilyRole.Caregiver && m.Kinship == null)
            .Select(m => m.UserId).ToListAsync(ct);
        if (hired.Count != ids.Count)
        {
            throw new DomainException("vault.caregiver_invalid", "Documents can only be opened to a caregiver, not to a relative.");
        }

        doc.SetCaregivers(ids, clock.GetUtcNow());
        Audit(familyId, callerId, "vault.shared", doc.Id);
        await db.SaveChangesAsync(ct);
        return Dto(doc, await TodayAsync(familyId, ct), true);
    }

    public async Task<(byte[] Bytes, string ContentType)> ReadFileAsync(Guid familyId, Guid id, Guid fileId, Guid callerId, FamilyAccessInfo access, CancellationToken ct)
    {
        await EnsureNotRelativeAsync(familyId, callerId, access, ct);
        var doc = await db.VaultDocuments.AsNoTracking().FirstOrDefaultAsync(d => d.Id == id && d.FamilyId == familyId, ct);
        var file = doc?.Files.FirstOrDefault(f => f.Id == fileId);
        if (doc is null || file is null || !Sees(doc, callerId, access) || await store.ReadAsync(file.StorageKey, ct) is not { } bytes)
        {
            throw new NotFoundException("vault.file_not_found", "Page not found.");
        }

        Audit(familyId, callerId, "vault.opened", doc.Id);
        await db.SaveChangesAsync(ct);
        return (bytes, file.ContentType);
    }

    /// <summary>
    /// Every hour: from 09:00 family time, parents hear once about each document that expires within 30 days (or
    /// already has).
    /// </summary>
    public async Task<int> ExpiryAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var horizon = DateOnly.FromDateTime(now.UtcDateTime).AddDays(VaultDocument.ExpiryNoticeDays + 1);
        var docs = await db.VaultDocuments.AsNoTracking().Where(d => d.ExpiresOn != null && d.ExpiresOn <= horizon).ToListAsync(ct);
        if (docs.Count == 0)
        {
            return 0;
        }

        var familyIds = docs.Select(d => d.FamilyId).Distinct().ToList();
        var zones = await db.Families.AsNoTracking().Where(f => familyIds.Contains(f.Id)).ToDictionaryAsync(f => f.Id, f => f.TimeZoneId, ct);
        var parents = (await db.FamilyMembers.AsNoTracking().Where(m => familyIds.Contains(m.FamilyId) && m.Role != FamilyRole.Caregiver)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { m.FamilyId, u.Id, u.Locale }).ToListAsync(ct))
            .ToLookup(p => p.FamilyId);
        var added = 0;
        foreach (var doc in docs)
        {
            var local = FamilyTimeZone.ToFamilyTime(now, zones[doc.FamilyId]);
            var daysLeft = doc.DaysLeft(DateOnly.FromDateTime(local.DateTime))!.Value;
            // Long-expired documents stay quiet: the notice is for the month before.
            if (local.Hour < 9 || daysLeft > VaultDocument.ExpiryNoticeDays || daysLeft < -7)
            {
                continue;
            }

            foreach (var p in parents[doc.FamilyId])
            {
                var (title, body) = VaultTexts.Expiring(p.Locale, doc, daysLeft);
                if (await publisher.AddAsync(p.Id, doc.FamilyId, NotificationKind.VaultExpiring, title, body, null, doc.Id,
                        $"vault-expiry:{doc.Id:N}:{doc.ExpiresOn:yyyyMMdd}:{p.Id:N}", ct))
                {
                    added++;
                }
            }
        }

        if (added > 0)
        {
            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }

        return added;
    }

    /// <summary>The page type from its first bytes: a photo format chats accept, or a PDF.</summary>
    public static string? Detect(ReadOnlySpan<byte> bytes) =>
        bytes.Length >= 5 && bytes[..5].SequenceEqual("%PDF-"u8) ? "application/pdf" : PhotoFormat.Detect(bytes);

    private static bool Sees(VaultDocument d, Guid callerId, FamilyAccessInfo access) =>
        access.IsParent || (d.CaregiverIds.Contains(callerId) && (d.ChildId is not { } c || access.SeesChild(c)));

    /// <summary>Relatives ("Aile üyesi") never see the vault, even if a document was once opened to them.</summary>
    private async Task EnsureNotRelativeAsync(Guid familyId, Guid callerId, FamilyAccessInfo access, CancellationToken ct)
    {
        if (!access.IsParent && await db.FamilyMembers.AnyAsync(m => m.FamilyId == familyId && m.UserId == callerId && m.Kinship != null, ct))
        {
            throw new ForbiddenException("vault.not_allowed", "The document vault is for parents.");
        }
    }

    private async Task<VaultDocument> FindAsync(Guid familyId, Guid id, CancellationToken ct) =>
        await db.VaultDocuments.FirstOrDefaultAsync(d => d.Id == id && d.FamilyId == familyId, ct)
        ?? throw new NotFoundException("vault.not_found", "Document not found.");

    private async Task<DateOnly> TodayAsync(Guid familyId, CancellationToken ct) =>
        FamilyTimeZone.LocalDate(clock.GetUtcNow(), await db.FamilyTimeZoneAsync(familyId, ct));

    private void Audit(Guid familyId, Guid userId, string action, Guid docId) =>
        db.AuditEntries.Add(new AuditEntry { FamilyId = familyId, ActorUserId = userId, Action = action, EntityType = "vault", EntityId = docId, At = clock.GetUtcNow() });

    private static VaultDocumentDto Dto(VaultDocument d, DateOnly today, bool parent)
    {
        var left = d.DaysLeft(today);
        return new VaultDocumentDto(d.Id, d.Title, d.Category, d.ChildId, d.Note, d.ExpiresOn, left, left <= VaultDocument.ExpiryNoticeDays, d.OnHealthCard,
            parent ? d.CaregiverIds : [], d.Files.OrderBy(f => f.Position).Select(f => new VaultFileDto(f.Id, f.ContentType, f.Size)).ToList(), d.UpdatedAt);
    }
}

public static class VaultTexts
{
    public static (string Title, string Body) Expiring(string? locale, VaultDocument doc, int daysLeft)
    {
        var lang = Locales.Normalize(locale);
        var date = doc.ExpiresOn!.Value.ToString("d MMMM yyyy", Texts.Culture(lang));
        var title = Texts.Get(lang, daysLeft < 0 ? "vault.expired.title" : "vault.expiring.title", ("title", doc.Title));
        var body = daysLeft switch
        {
            < 0 => Texts.Get(lang, "vault.expired.body", ("date", date)),
            0 => Texts.Get(lang, "vault.expiring.today"),
            _ => Texts.Plural(lang, "vault.expiring.body", daysLeft, ("date", date)),
        };
        return (title, body);
    }
}

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/vault")]
public class VaultController(VaultService vault) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet]
    public Task<IReadOnlyList<VaultDocumentDto>> List(Guid familyId, CancellationToken ct) => vault.ListAsync(familyId, User.UserId(), HttpContext.Access(), ct);

    [HttpPost]
    [ProducesResponseType<VaultDocumentDto>(201)]
    public async Task<IActionResult> Create(Guid familyId, VaultDocumentRequest request, CancellationToken ct) =>
        StatusCode(201, await vault.SaveAsync(familyId, null, request, User.UserId(), ct));

    [HttpPut("{id:guid}")]
    public Task<VaultDocumentDto> Update(Guid familyId, Guid id, VaultDocumentRequest request, CancellationToken ct) =>
        vault.SaveAsync(familyId, id, request, User.UserId(), ct);

    [HttpDelete("{id:guid}")]
    public async Task<IActionResult> Delete(Guid familyId, Guid id, CancellationToken ct)
    {
        await vault.DeleteAsync(familyId, id, User.UserId(), ct);
        return NoContent();
    }

    [HttpPost("{id:guid}/files")]
    [RequestSizeLimit(VaultService.MaxFileBytes + 64 * 1024)]
    public async Task<VaultDocumentDto> AddFile(Guid familyId, Guid id, IFormFile? file, CancellationToken ct)
    {
        if (file is null || file.Length == 0 || file.Length > VaultService.MaxFileBytes)
        {
            throw new DomainException("vault.file_invalid", "Add a photo (JPEG, PNG, WebP, HEIC) or a PDF up to 15 MB.");
        }

        using var ms = new MemoryStream();
        await file.CopyToAsync(ms, ct);
        return await vault.AddFileAsync(familyId, id, ms.ToArray(), User.UserId(), ct);
    }

    [HttpDelete("{id:guid}/files/{fileId:guid}")]
    public Task<VaultDocumentDto> DeleteFile(Guid familyId, Guid id, Guid fileId, CancellationToken ct) =>
        vault.DeleteFileAsync(familyId, id, fileId, User.UserId(), ct);

    [HttpPut("{id:guid}/caregivers")]
    public Task<VaultDocumentDto> Caregivers(Guid familyId, Guid id, VaultCaregiversRequest request, CancellationToken ct) =>
        vault.SetCaregiversAsync(familyId, id, request.UserIds, User.UserId(), ct);

    /// <summary>One page, decrypted; never cached.</summary>
    [CaregiverAllowed]
    [HttpGet("{id:guid}/files/{fileId:guid}")]
    public async Task<IActionResult> Page(Guid familyId, Guid id, Guid fileId, CancellationToken ct)
    {
        var (bytes, contentType) = await vault.ReadFileAsync(familyId, id, fileId, User.UserId(), HttpContext.Access(), ct);
        Response.Headers.CacheControl = "no-store";
        return File(bytes, contentType);
    }
}
