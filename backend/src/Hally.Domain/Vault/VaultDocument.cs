using Hally.Domain.Common;

namespace Hally.Domain.Vault;

public enum VaultCategory
{
    Identity,
    Health,
    Insurance,
    School,
    Other,
}

/// <summary>
/// Belge kasası: one family document (an ID card, a vaccination card, a policy, a school paper) with its pages,
/// stored encrypted. Only parents see the vault; a parent can open a single document to a hired caregiver. Relatives
/// and the child's phone never see it.
/// </summary>
public class VaultDocument : Entity
{
    public const int MaxTitle = 80;
    public const int MaxNote = 500;
    public const int MaxFiles = 4;
    public const int MaxPerFamily = 300;

    /// <summary>Parents hear about an expiry this many days before.</summary>
    public const int ExpiryNoticeDays = 30;

    private VaultDocument() { }

    public VaultDocument(Guid familyId, Guid createdByUserId, DateTimeOffset now)
    {
        FamilyId = familyId;
        CreatedByUserId = createdByUserId;
        CreatedAt = now;
        UpdatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid? CreatedByUserId { get; private set; }
    public DateTimeOffset UpdatedAt { get; private set; }
    public string Title { get; private set; } = default!;
    public VaultCategory Category { get; private set; }

    /// <summary>Whose document it is; null for a parent's or the whole family's.</summary>
    public Guid? ChildId { get; private set; }

    public string? Note { get; private set; }
    public DateOnly? ExpiresOn { get; private set; }

    /// <summary>"Ela'nın sağlık kartında göster": listed on the child's health card for whoever may open it.</summary>
    public bool OnHealthCard { get; private set; }

    /// <summary>Hired caregivers a parent opened this document to.</summary>
    public List<Guid> CaregiverIds { get; private set; } = [];

    public List<VaultFile> Files { get; private set; } = [];

    public void Update(string title, VaultCategory category, Guid? childId, string? note, DateOnly? expiresOn, bool onHealthCard, DateTimeOffset now)
    {
        title = (title ?? "").Trim();
        if (title.Length is 0 or > MaxTitle)
        {
            throw new DomainException("vault.title_invalid", $"Title must be 1-{MaxTitle} characters.");
        }

        if (!Enum.IsDefined(category))
        {
            throw new DomainException("vault.category_invalid", "Unknown category.");
        }

        note = string.IsNullOrWhiteSpace(note) ? null : note.Trim();
        if (note is { Length: > MaxNote })
        {
            throw new DomainException("vault.note_invalid", $"Note must be at most {MaxNote} characters.");
        }

        Title = title;
        Category = category;
        ChildId = childId;
        Note = note;
        ExpiresOn = expiresOn;
        OnHealthCard = childId is not null && onHealthCard;
        UpdatedAt = now;
    }

    public void SetCaregivers(IEnumerable<Guid> userIds, DateTimeOffset now)
    {
        CaregiverIds = userIds.Distinct().ToList();
        UpdatedAt = now;
    }

    public VaultFile AddFile(string storageKey, string contentType, long size, DateTimeOffset now)
    {
        if (Files.Count >= MaxFiles)
        {
            throw new DomainException("vault.too_many_files", $"A document can have at most {MaxFiles} pages.");
        }

        var file = new VaultFile(Id, Files.Count == 0 ? 0 : Files.Max(f => f.Position) + 1, storageKey, contentType, size, now);
        Files.Add(file);
        UpdatedAt = now;
        return file;
    }

    /// <summary>Days until <see cref="ExpiresOn"/> (negative once expired); null without a date.</summary>
    public int? DaysLeft(DateOnly today) => ExpiresOn is { } e ? e.DayNumber - today.DayNumber : null;
}

/// <summary>One page of a document: a photo (front, back) or a PDF, encrypted in the document store.</summary>
public class VaultFile : Entity
{
    private VaultFile() { }

    public VaultFile(Guid documentId, int position, string storageKey, string contentType, long size, DateTimeOffset now)
    {
        DocumentId = documentId;
        Position = position;
        StorageKey = storageKey;
        ContentType = contentType;
        Size = size;
        CreatedAt = now;
    }

    public Guid DocumentId { get; private set; }
    public int Position { get; private set; }
    public string StorageKey { get; private set; } = default!;
    public string ContentType { get; private set; } = default!;
    public long Size { get; private set; }
}
