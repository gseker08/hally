using Hally.Domain.Common;

namespace Hally.Domain.Expenses;

public enum ExpenseCategory
{
    School,
    Health,
    Clothes,
    Activity,
    Food,
    Other,

    /// <summary>A relative's medicines ("İlaç").</summary>
    Medicine,

    /// <summary>Diapers, wipes, pads ("Bakım malzemesi").</summary>
    CareSupplies,

    /// <summary>A paid carer ("Bakıcı").</summary>
    CareStaff,
}

/// <summary>
/// A cost one adult paid, for the household/children or for a relative (<see cref="ChildId"/> of a care person). It is
/// split among <see cref="SharedWith"/>, fixed when it was added (so someone joining later does not change old shares):
/// equally, or by <see cref="Weights"/> (percentages in the same order, e.g. 50/25/25).
/// </summary>
public class Expense : Entity
{
    public const decimal MaxAmount = 1_000_000m;

    private Expense() { }

    public Expense(Guid familyId, string title, decimal amount, ExpenseCategory category, DateOnly date, Guid paidByUserId,
        IReadOnlyList<Guid> sharedWith, Guid? childId, string? note, Guid createdByUserId, DateTimeOffset now,
        IReadOnlyList<int>? weights = null, bool repeatMonthly = false, Guid? repeatOfId = null)
    {
        if (string.IsNullOrWhiteSpace(title) || title.Trim().Length > 80)
        {
            throw new DomainException("expense.title_invalid", "Title must be 1-80 characters.");
        }

        if (amount <= 0 || amount > MaxAmount || decimal.Round(amount, 2) != amount)
        {
            throw new DomainException("expense.amount_invalid", "Amount must be above 0, at most 1,000,000, with up to 2 decimals.");
        }

        // The payer can be someone outside the split only for a relative's costs ("Güler'in eşi ödedi").
        if (sharedWith.Count == 0 || (childId is null && !sharedWith.Contains(paidByUserId)))
        {
            throw new DomainException("expense.share_invalid", "The payer must be one of the adults sharing it.");
        }

        if (note is { Length: > 200 })
        {
            throw new DomainException("expense.note_too_long", "Note can be up to 200 characters.");
        }

        var people = sharedWith.Distinct().ToList();
        if (weights is not null && (weights.Count != people.Count || weights.Any(w => w < 0 || w > 100) || weights.Sum() != 100 || weights.All(w => w == 0)))
        {
            throw new DomainException("expense.weights_invalid", "Percentages must be one per person, 0-100, adding up to 100.");
        }

        FamilyId = familyId;
        Title = title.Trim();
        Amount = amount;
        Category = category;
        Weights = weights?.ToList();
        RepeatMonthly = repeatMonthly && repeatOfId is null;
        RepeatOfId = repeatOfId;
        Date = date;
        PaidByUserId = paidByUserId;
        SharedWith = people;
        ChildId = childId;
        Note = string.IsNullOrWhiteSpace(note) ? null : note.Trim();
        CreatedByUserId = createdByUserId;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public string Title { get; private set; } = default!;
    public decimal Amount { get; private set; }
    public ExpenseCategory Category { get; private set; }
    public DateOnly Date { get; private set; }
    public Guid PaidByUserId { get; private set; }
    public List<Guid> SharedWith { get; private set; } = [];
    public Guid? ChildId { get; private set; }
    public string? Note { get; private set; }
    public Guid? CreatedByUserId { get; private set; }

    /// <summary>Percent per <see cref="SharedWith"/> entry (same order); null splits equally.</summary>
    public List<int>? Weights { get; private set; }

    /// <summary>"Her ay tekrarla": the first of a series (a paid carer's salary); a copy is added on the same day every month.</summary>
    public bool RepeatMonthly { get; private set; }

    /// <summary>The series a monthly copy belongs to.</summary>
    public Guid? RepeatOfId { get; private set; }

    /// <summary>The month's copy of a repeating expense: same everything, on <paramref name="date"/>.</summary>
    public Expense NextCopy(DateOnly date, DateTimeOffset now) =>
        new(FamilyId, Title, Amount, Category, date, PaidByUserId, SharedWith, ChildId, Note, CreatedByUserId ?? PaidByUserId, now, Weights, false, Id);

    public void StopRepeating() => RepeatMonthly = false;

    /// <summary>Each sharer's part; rounding leftovers (a kuruş or two) stay with the payer, or with the first sharer
    /// when the payer is not one of them.</summary>
    public decimal ShareOf(Guid userId)
    {
        var index = SharedWith.IndexOf(userId);
        if (index < 0)
        {
            return 0;
        }

        decimal Part(int i) => Weights is { } w
            ? decimal.Floor(Amount * w[i]) / 100
            : decimal.Floor(Amount * 100 / SharedWith.Count) / 100;
        var leftover = Amount - Enumerable.Range(0, SharedWith.Count).Sum(Part);
        var keeper = SharedWith.Contains(PaidByUserId) ? PaidByUserId : SharedWith[0];
        return Part(index) + (userId == keeper ? leftover : 0);
    }
}

/// <summary>Money one adult gave another to even out ("Mehmet paid Ayşe 350 TL").</summary>
public class Settlement : Entity
{
    private Settlement() { }

    public Settlement(Guid familyId, Guid fromUserId, Guid toUserId, decimal amount, DateOnly date, DateTimeOffset now, Guid? personId = null)
    {
        if (fromUserId == toUserId)
        {
            throw new DomainException("settlement.same_person", "Pick the other adult.");
        }

        if (amount <= 0 || amount > Expense.MaxAmount || decimal.Round(amount, 2) != amount)
        {
            throw new DomainException("expense.amount_invalid", "Amount must be above 0, at most 1,000,000, with up to 2 decimals.");
        }

        FamilyId = familyId;
        FromUserId = fromUserId;
        ToUserId = toUserId;
        Amount = amount;
        Date = date;
        PersonId = personId;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }

    /// <summary>Evening out a relative's care costs ("Babam'ın masrafı"); null for the household's.</summary>
    public Guid? PersonId { get; private set; }

    public Guid FromUserId { get; private set; }
    public Guid ToUserId { get; private set; }
    public decimal Amount { get; private set; }
    public DateOnly Date { get; private set; }

    /// <summary>
    /// Net per adult (positive: the others owe them) from all expenses and settlements.
    /// </summary>
    public static Dictionary<Guid, decimal> Balances(IEnumerable<Expense> expenses, IEnumerable<Settlement> settlements)
    {
        var net = new Dictionary<Guid, decimal>();
        void Add(Guid u, decimal v) => net[u] = net.GetValueOrDefault(u) + v;
        foreach (var e in expenses)
        {
            Add(e.PaidByUserId, e.Amount);
            foreach (var u in e.SharedWith)
            {
                Add(u, -e.ShareOf(u));
            }
        }

        foreach (var s in settlements)
        {
            Add(s.FromUserId, s.Amount);
            Add(s.ToUserId, -s.Amount);
        }

        return net;
    }
}

/// <summary>
/// Who shares a relative's care costs ("Babam'ın masraflarını kimler paylaşır?"): for example the three siblings but
/// not a spouse, equally or by percentages. Only these adults, the payer and <see cref="ViewerIds"/> see the costs.
/// Without a row, every adult of the family shares equally.
/// </summary>
public class CareCostSettings : Entity
{
    private CareCostSettings() { }

    public CareCostSettings(Guid familyId, Guid personId, DateTimeOffset now)
    {
        FamilyId = familyId;
        PersonId = personId;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid PersonId { get; private set; }
    public List<Guid> SharerIds { get; private set; } = [];

    /// <summary>Percent per <see cref="SharerIds"/> entry; null splits equally.</summary>
    public List<int>? Weights { get; private set; }

    /// <summary>Other adults who may see (not share) the costs, e.g. a spouse.</summary>
    public List<Guid> ViewerIds { get; private set; } = [];

    public void Set(IReadOnlyList<Guid> sharers, IReadOnlyList<int>? weights, IReadOnlyList<Guid> viewers)
    {
        var people = sharers.Distinct().ToList();
        if (people.Count == 0)
        {
            throw new DomainException("expense.share_invalid", "Pick at least one adult.");
        }

        if (weights is not null && (weights.Count != people.Count || weights.Any(w => w < 0 || w > 100) || weights.Sum() != 100))
        {
            throw new DomainException("expense.weights_invalid", "Percentages must be one per person, 0-100, adding up to 100.");
        }

        SharerIds = people;
        Weights = weights?.ToList();
        ViewerIds = viewers.Distinct().Where(v => !people.Contains(v)).ToList();
    }

    public bool Sees(Guid userId) => SharerIds.Contains(userId) || ViewerIds.Contains(userId);
}
