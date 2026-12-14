using Hally.Domain.Common;

namespace Hally.Domain.Shopping;

/// <summary>One line on the family's shared shopping list. Checked items stay (crossed out) until someone clears them.
/// A line can be for a relative ("Babam için"): then someone says "Ben alırım" (<see cref="TakenByUserId"/>) and the
/// relative sees on their Kolay mod phone who is bringing it.</summary>
public class ShoppingItem : Entity
{
    public const int MaxTextLength = 80;
    public const int MaxQuantityLength = 20;

    private ShoppingItem() { }

    public ShoppingItem(Guid familyId, Guid addedByUserId, string text, string? quantity, DateTimeOffset now)
    {
        FamilyId = familyId;
        AddedByUserId = addedByUserId;
        CreatedAt = now;
        Edit(text, quantity);
    }

    /// <summary>A need for a relative, written by a family member or (with <paramref name="addedByUserId"/> null) by the
    /// relative on their Kolay mod phone.</summary>
    public static ShoppingItem ForPerson(Guid familyId, Guid personId, Guid? addedByUserId, string text, string? quantity, bool neededToday,
        bool health, DateTimeOffset now)
    {
        var item = new ShoppingItem
        {
            FamilyId = familyId,
            AddedByUserId = addedByUserId,
            ForPersonId = personId,
            AddedByPerson = addedByUserId is null,
            NeededToday = neededToday,
            Health = health,
            CreatedAt = now,
        };
        item.Edit(text, quantity);
        return item;
    }

    public Guid FamilyId { get; private set; }
    public string Text { get; private set; } = default!;

    /// <summary>Free text such as "2 kg" or "3 adet".</summary>
    public string? Quantity { get; private set; }

    public Guid? AddedByUserId { get; private set; }
    public DateTimeOffset? CheckedAt { get; private set; }
    public Guid? CheckedByUserId { get; private set; }

    public bool IsChecked => CheckedAt is not null;

    /// <summary>The relative this is for (a care person, <c>Child.Kind = Elder</c>); null for the household list.</summary>
    public Guid? ForPersonId { get; private set; }

    /// <summary>The relative wrote it on their own phone.</summary>
    public bool AddedByPerson { get; private set; }

    /// <summary>"Bugün lazım": nobody taking it within a few hours brings a reminder.</summary>
    public bool NeededToday { get; private set; }

    /// <summary>A medicine or other health item ("İlacım bitiyor"): only adults allowed to see the person's health data see it.</summary>
    public bool Health { get; private set; }

    /// <summary>"Ben alırım": who is bringing it.</summary>
    public Guid? TakenByUserId { get; private set; }

    public DateTimeOffset? TakenAt { get; private set; }

    /// <summary>The expense written for it after buying ("₺185 masrafa eklendi").</summary>
    public Guid? ExpenseId { get; private set; }

    /// <summary>"Ben alırım". Someone else already bringing it is a conflict; taking it again yourself changes nothing.</summary>
    public void Take(Guid userId, DateTimeOffset now)
    {
        if (TakenByUserId == userId)
        {
            return;
        }

        if (TakenByUserId is not null)
        {
            throw new DomainException("shopping.already_taken", "Someone else is already bringing it.");
        }

        if (IsChecked)
        {
            throw new DomainException("shopping.already_bought", "It was already bought.");
        }

        TakenByUserId = userId;
        TakenAt = now;
    }

    /// <summary>"Vazgeç": the item is open again.</summary>
    public void Release()
    {
        TakenByUserId = null;
        TakenAt = null;
    }

    public void LinkExpense(Guid expenseId) => ExpenseId = expenseId;

    /// <summary>Lower-cased text, so "Süt" and "süt" are the same item.</summary>
    public static string Normalize(string text) => text.Trim().ToLower(System.Globalization.CultureInfo.GetCultureInfo("tr-TR"));

    public void Edit(string text, string? quantity)
    {
        if (string.IsNullOrWhiteSpace(text) || text.Trim().Length > MaxTextLength)
        {
            throw new DomainException("shopping.text_invalid", $"Item must be 1-{MaxTextLength} characters.");
        }

        if (quantity is { } q && q.Trim().Length > MaxQuantityLength)
        {
            throw new DomainException("shopping.quantity_invalid", $"Quantity is at most {MaxQuantityLength} characters.");
        }

        Text = text.Trim();
        Quantity = string.IsNullOrWhiteSpace(quantity) ? null : quantity.Trim();
    }

    public void Check(Guid userId, DateTimeOffset now)
    {
        if (IsChecked)
        {
            return;
        }

        CheckedAt = now;
        CheckedByUserId = userId;
        if (ForPersonId is not null && TakenByUserId is null)
        {
            TakenByUserId = userId;
            TakenAt = now;
        }
    }

    public void Uncheck()
    {
        CheckedAt = null;
        CheckedByUserId = null;
    }
}
