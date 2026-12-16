using Hally.Domain.Common;

namespace Hally.Domain.Expecting;

/// <summary>
/// "Kıpırdadı!": one tap by the pregnant person, the time a movement was felt. Hally only shows the pattern (which hours
/// of the day); there is no count target and no "too few" alert, because health services advise not to count kicks
/// and to call the midwife or maternity unit straight away when movements slow down or change.
/// </summary>
public class PregnancyKick : Entity
{
    public const int MaxNote = 120;

    private PregnancyKick() { }

    public PregnancyKick(Guid familyId, Guid pregnancyId, DateTimeOffset at, string? note, Guid loggedBy, bool first, int? baby = null)
    {
        Baby = baby;
        FamilyId = familyId;
        PregnancyId = pregnancyId;
        At = at;
        Note = Clean(note);
        LoggedByUserId = loggedBy;
        First = first;
    }

    public Guid FamilyId { get; private set; }
    public Guid PregnancyId { get; private set; }
    public DateTimeOffset At { get; private set; }

    /// <summary>Twins and more: which baby it was (0-based), or null for "Bilmiyorum" (and for a single baby).</summary>
    public int? Baby { get; private set; }

    /// <summary>"hıçkırık gibi".</summary>
    public string? Note { get; private set; }
    public Guid LoggedByUserId { get; private set; }

    /// <summary>The very first one: it also becomes an "İlkler" memory.</summary>
    public bool First { get; private set; }

    /// <summary>"Ben de hissettim": others who felt it too (people who see everything).</summary>
    public List<Guid> FeltBy { get; private set; } = [];

    public void FeltToo(Guid userId)
    {
        if (!FeltBy.Contains(userId))
        {
            FeltBy = [.. FeltBy, userId];
        }
    }

    internal static string? Clean(string? note)
    {
        var n = note?.Trim();
        if (string.IsNullOrEmpty(n))
        {
            return null;
        }

        return n.Length > MaxNote ? throw new DomainException("pregnancy.note_too_long", "The note is too long.") : n;
    }
}

/// <summary>What an "İlkler" (bebek defteri) memory is about.</summary>
public enum PregnancyMemoryKind
{
    FirstKick,

    /// <summary>Written by the pregnant person: "İlk ultrason", "Ela'ya söyledik".</summary>
    Custom,
}

/// <summary>"İlkler": the baby book's first pages, kept with the pregnancy (and its archive after the birth).</summary>
public class PregnancyMemory : Entity
{
    public const int MaxTitle = 60;

    private PregnancyMemory() { }

    public PregnancyMemory(Guid familyId, Guid pregnancyId, PregnancyMemoryKind kind, string? title, DateOnly on, int week, string? note,
        Guid createdBy, DateTimeOffset now, Guid? kickId = null)
    {
        var t = title?.Trim();
        if (kind == PregnancyMemoryKind.Custom && string.IsNullOrEmpty(t))
        {
            throw new DomainException("pregnancy.memory_title_required", "Give the memory a title.");
        }

        if (t?.Length > MaxTitle)
        {
            throw new DomainException("pregnancy.memory_title_too_long", "The title is too long.");
        }

        FamilyId = familyId;
        PregnancyId = pregnancyId;
        Kind = kind;
        Title = string.IsNullOrEmpty(t) ? null : t;
        On = on;
        Week = week;
        Note = PregnancyKick.Clean(note);
        CreatedByUserId = createdBy;
        CreatedAt = now;
        KickId = kickId;
    }

    public Guid FamilyId { get; private set; }
    public Guid PregnancyId { get; private set; }
    public PregnancyMemoryKind Kind { get; private set; }
    public string? Title { get; private set; }
    public DateOnly On { get; private set; }
    public int Week { get; private set; }
    public string? Note { get; private set; }
    public Guid CreatedByUserId { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }
    public Guid? KickId { get; private set; }
}
