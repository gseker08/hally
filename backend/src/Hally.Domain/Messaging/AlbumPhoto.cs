using Hally.Domain.Common;

namespace Hally.Domain.Messaging;

/// <summary>
/// A chat photo in the family album. Family-chat photos are added on their own; a direct-chat photo only when someone in
/// that chat taps "Albüme ekle". The photo itself stays on the message (one encrypted copy): deleting the message
/// deletes this row, while "Albümden çıkar" only sets <see cref="Removed"/> so the photo is not added again.
/// </summary>
public class AlbumPhoto : Entity
{
    public const int MaxChildren = 10;

    private AlbumPhoto() { }

    public AlbumPhoto(FamilyMessage message, Guid? addedByUserId, DateTimeOffset now)
    {
        if (message.PhotoKey is null)
        {
            throw new DomainException("album.not_a_photo", "Only a photo message can go into the album.");
        }

        FamilyId = message.FamilyId;
        MessageId = message.Id;
        AddedByUserId = addedByUserId;
        TakenAt = message.CreatedAt;
        CreatedAt = now;
        UpdatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid MessageId { get; private set; }

    /// <summary>Who tapped "Albüme ekle"; null when the family chat added it.</summary>
    public Guid? AddedByUserId { get; private set; }

    /// <summary>When the photo was sent; the album is grouped by this month.</summary>
    public DateTimeOffset TakenAt { get; private set; }
    public DateTimeOffset UpdatedAt { get; private set; }

    /// <summary>Taken out of the album; the chat message stays.</summary>
    public bool Removed { get; private set; }
    public bool Favorite { get; private set; }

    /// <summary>Children in the photo ("Etiketle").</summary>
    public List<Guid> ChildIds { get; private set; } = [];

    public void Restore(Guid userId, DateTimeOffset now)
    {
        Removed = false;
        AddedByUserId ??= userId;
        UpdatedAt = now;
    }

    public void Remove(DateTimeOffset now)
    {
        Removed = true;
        Favorite = false;
        UpdatedAt = now;
    }

    public void SetFavorite(bool favorite, DateTimeOffset now)
    {
        Favorite = favorite;
        UpdatedAt = now;
    }

    public void Tag(IEnumerable<Guid> childIds, DateTimeOffset now)
    {
        var ids = childIds.Distinct().ToList();
        if (ids.Count > MaxChildren)
        {
            throw new DomainException("album.too_many_children", $"Tag up to {MaxChildren} children.");
        }

        ChildIds = ids;
        UpdatedAt = now;
    }
}
