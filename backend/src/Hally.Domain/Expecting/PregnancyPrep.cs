using Hally.Domain.Common;

namespace Hally.Domain.Expecting;

/// <summary>The three ready-made lists of "Hazırlık".</summary>
public enum PregnancyPrepList
{
    /// <summary>"Hastane çantası", in three parts: hers, the baby's and the partner's.</summary>
    HospitalBag,

    /// <summary>"Bebek odası".</summary>
    Nursery,

    /// <summary>"Eve dönüş · ilk hafta": the first week at home.</summary>
    HomeWeek,
}

/// <summary>Whose part of the hospital bag an item is in; <see cref="None"/> for the other lists.</summary>
public enum PregnancyPrepSection
{
    None,
    Mother,
    Baby,
    Partner,
}

/// <summary>
/// One thing to get ready for the baby ("Ana kucağı / oto koltuğu"). The lists start from Hally's suggestions in the
/// language of whoever opens them first and are the family's to change. An item can be given to someone who sees the
/// pregnancy; someone who sees only the countdown sees just the items given to them, never the rest.
/// <see cref="PerBaby"/> items are needed once per baby: with twins the app shows "×2".
/// </summary>
public class PregnancyPrepItem : Entity
{
    public const int MaxText = 80;
    public const int MaxPerList = 60;

    private PregnancyPrepItem() { }

    public PregnancyPrepItem(Guid familyId, Guid pregnancyId, PregnancyPrepList list, PregnancyPrepSection section, string text, bool perBaby,
        int position, DateTimeOffset now)
    {
        if (list != PregnancyPrepList.HospitalBag)
        {
            section = PregnancyPrepSection.None;
        }
        else if (section == PregnancyPrepSection.None)
        {
            section = PregnancyPrepSection.Mother;
        }

        FamilyId = familyId;
        PregnancyId = pregnancyId;
        List = list;
        Section = section;
        Position = position;
        CreatedAt = now;
        Rename(text, perBaby);
    }

    public Guid FamilyId { get; private set; }
    public Guid PregnancyId { get; private set; }
    public PregnancyPrepList List { get; private set; }
    public PregnancyPrepSection Section { get; private set; }
    public string Text { get; private set; } = default!;

    /// <summary>Needed once per baby (car seat, cot, clothes): multiplied by the number of babies.</summary>
    public bool PerBaby { get; private set; }

    public int Position { get; private set; }

    /// <summary>"Mert'te": who takes care of it; null while it is nobody's.</summary>
    public Guid? AssigneeUserId { get; private set; }

    public bool Done { get; private set; }
    public Guid? DoneByUserId { get; private set; }
    public DateTimeOffset? DoneAt { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }

    public void Rename(string text, bool perBaby)
    {
        var t = (text ?? "").Trim();
        if (t.Length is 0 or > MaxText)
        {
            throw new DomainException("prep.items_invalid", $"An item is 1-{MaxText} characters.");
        }

        Text = t;
        PerBaby = perBaby;
    }

    public void Assign(Guid? userId) => AssigneeUserId = userId;

    public void Check(bool done, Guid userId, DateTimeOffset now)
    {
        Done = done;
        DoneByUserId = done ? userId : null;
        DoneAt = done ? now : null;
    }
}
