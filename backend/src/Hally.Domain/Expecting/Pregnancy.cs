using Hally.Domain.Common;

namespace Hally.Domain.Expecting;

/// <summary>What another family member sees of a pregnancy ("Kimler görsün?").</summary>
public enum PregnancyView
{
    /// <summary>Week, due date, check-ups and results: for the partner the pregnant person chooses.</summary>
    Full,

    /// <summary>Only the countdown and the help list: for an "Aile üyesi" or a caregiver.</summary>
    Countdown,
}

/// <summary>
/// "Bebek bekliyorum": a pregnancy, always the own record of the family member who is pregnant
/// (<see cref="CarrierUserId"/>). Nobody records a pregnancy for someone else, and nobody outside the family (user's
/// rule, 2026-12-14). It is health data (KVKK special category): it needs explicit consent and by default only the
/// pregnant person sees it; they share it person by person (<see cref="FullViewers"/>, <see cref="CountdownViewers"/>)
/// and can let the children's phones show a "Kardeşin geliyor" countdown. When the baby is born the pregnancy becomes
/// a child profile (<see cref="BornChildId"/>) and is kept as an archive or deleted.
/// </summary>
public class Pregnancy : Entity
{
    public const int MaxNickname = 30;

    /// <summary>Twins, triplets…: "4+" in the app goes up to this.</summary>
    public const int MaxBabies = 6;

    /// <summary>A full term is 40 weeks (280 days) from the last period.</summary>
    public const int TermDays = 280;

    /// <summary>The due date may have just passed (babies come late) but not by more than this.</summary>
    public const int MaxDaysOverdue = 42;

    private Pregnancy() { }

    public Pregnancy(Guid familyId, Guid carrierUserId, string? nickname, DateOnly dueDate, DateOnly today, DateTimeOffset now,
        int babyCount = 1, IReadOnlyList<string?>? nicknames = null)
    {
        FamilyId = familyId;
        CarrierUserId = carrierUserId;
        CreatedAt = now;
        ConsentAt = now;
        Update(nickname, dueDate, today, babyCount, nicknames);
    }

    public Guid FamilyId { get; private set; }

    /// <summary>The pregnant family member; the record is theirs alone to change, share or delete.</summary>
    public Guid CarrierUserId { get; private set; }

    /// <summary>What the family calls the (first) baby for now ("Fıstık"); optional. Same as <c>Nicknames[0]</c>.</summary>
    public string? Nickname { get; private set; }

    /// <summary>How many babies: 1, or 2 for twins, 3 for triplets… (up to <see cref="MaxBabies"/>).</summary>
    public int BabyCount { get; private set; } = 1;

    /// <summary>One nickname per baby ("Fıstık", "Badem"); an empty string for a baby without one yet. Always
    /// <see cref="BabyCount"/> long.</summary>
    public List<string> Nicknames { get; private set; } = [];

    /// <summary>All the child profiles made at the birth (twins: two); the first is also <see cref="BornChildId"/>.</summary>
    public List<Guid> BornChildIds { get; private set; } = [];

    /// <summary>The estimated due date the doctor gave (or 280 days after the last period).</summary>
    public DateOnly DueDate { get; private set; }

    public DateTimeOffset CreatedAt { get; private set; }

    /// <summary>When the pregnant person gave explicit consent for keeping this health data.</summary>
    public DateTimeOffset ConsentAt { get; private set; }

    /// <summary>Family members who see everything (week, check-ups, results).</summary>
    public List<Guid> FullViewers { get; private set; } = [];

    /// <summary>Family members who see only the countdown and the help list.</summary>
    public List<Guid> CountdownViewers { get; private set; } = [];

    /// <summary>The children's phones show "Kardeşin geliyor" with the days left (nothing else).</summary>
    public bool ShowToChildren { get; private set; }

    /// <summary>Set when the baby was born and added as a child; the pregnancy is then an archive.</summary>
    public DateTimeOffset? BornAt { get; private set; }

    public Guid? BornChildId { get; private set; }

    /// <summary>Closed without a birth ("Hamilelik kaydını kapat"): no reason is asked and nobody is told. The record
    /// stays in the pregnant person's archive, seen only by them.</summary>
    public DateTimeOffset? ClosedAt { get; private set; }

    public bool Active => BornAt is null && ClosedAt is null;

    /// <summary>The "Hazırlık" lists were filled with Hally's suggestions once; emptying them does not bring them back.</summary>
    public bool PrepSeeded { get; private set; }

    public void MarkPrepSeeded() => PrepSeeded = true;

    /// <summary>Closes the record quietly: the countdown, week card and reminders go, and no one else sees it any more.</summary>
    public void Close(DateTimeOffset now)
    {
        if (!Active)
        {
            return;
        }

        ClosedAt = now;
        FullViewers = [];
        CountdownViewers = [];
        ShowToChildren = false;
    }

    /// <param name="nicknames">One per baby; when left out, <paramref name="nickname"/> names the first baby and the
    /// others keep the names they had.</param>
    public void Update(string? nickname, DateOnly dueDate, DateOnly today, int? babyCount = null, IReadOnlyList<string?>? nicknames = null)
    {
        var count = babyCount ?? Math.Max(BabyCount, nicknames?.Count ?? 1);
        if (count < 1 || count > MaxBabies)
        {
            throw new DomainException("pregnancy.baby_count_invalid", "Choose how many babies.");
        }

        if (nicknames is not null && nicknames.Count > count)
        {
            throw new DomainException("pregnancy.baby_count_invalid", "Choose how many babies.");
        }

        var names = Enumerable.Range(0, count)
            .Select(i => Clean(nicknames is not null ? nicknames.ElementAtOrDefault(i) : i == 0 ? nickname : Nicknames.ElementAtOrDefault(i)))
            .ToList();
        if (names.Any(n => n is { Length: > MaxNickname }))
        {
            throw new DomainException("pregnancy.nickname_too_long", $"Keep the name under {MaxNickname} characters.");
        }

        if (dueDate < today.AddDays(-MaxDaysOverdue) || dueDate > today.AddDays(TermDays + 7))
        {
            throw new DomainException("pregnancy.due_date_invalid", "Check the due date.");
        }

        BabyCount = count;
        Nicknames = names.Select(n => n ?? "").ToList();
        Nickname = names[0];
        DueDate = dueDate;
    }

    private static string? Clean(string? name) => string.IsNullOrWhiteSpace(name) ? null : name.Trim();

    /// <summary>The nickname of baby <paramref name="index"/> (0-based), or null when it has none.</summary>
    /// <summary>"İsim bulalım": the name decided for each baby ("" = not yet). Kept out of the nickname unless they
    /// choose to show it, so a name can stay a surprise until the birth (then it fills the "Bebek doğdu" form).</summary>
    public List<string> ChosenNames { get; private set; } = [];

    public string? ChosenNameOf(int index) => ChosenNames.ElementAtOrDefault(index) is { Length: > 0 } n ? n : null;

    /// <summary>Decide (or undecide, with null) the name of one baby; <paramref name="showAsNickname"/> also puts it in
    /// place of the nickname everyone who sees the pregnancy sees.</summary>
    public void ChooseName(int baby, string? name, bool showAsNickname)
    {
        if (baby < 0 || baby >= BabyCount)
        {
            throw new DomainException("pregnancy.baby_invalid", "Choose which baby.");
        }

        var clean = name is null ? "" : BabyName.Clean(name);
        var list = Enumerable.Range(0, BabyCount).Select(i => ChosenNames.ElementAtOrDefault(i) ?? "").ToList();
        list[baby] = clean;
        ChosenNames = list;
        if (showAsNickname && clean.Length > 0)
        {
            if (BabyCount == 1)
            {
                Nickname = clean.Length > MaxNickname ? clean[..MaxNickname] : clean;
            }
            else
            {
                var nicks = Enumerable.Range(0, BabyCount).Select(i => Nicknames.ElementAtOrDefault(i) ?? "").ToList();
                nicks[baby] = clean.Length > MaxNickname ? clean[..MaxNickname] : clean;
                Nicknames = nicks;
                Nickname = nicks[0].Length > 0 ? nicks[0] : Nickname;
            }
        }
    }

    public string? NicknameOf(int index) => Nicknames.ElementAtOrDefault(index) is { Length: > 0 } n ? n : null;

    /// <summary>"Kimler görsün?": replaces who sees what. The caller checks that each id is an adult of this family
    /// and not the pregnant person themselves.</summary>
    public void Share(IEnumerable<Guid> full, IEnumerable<Guid> countdown, bool showToChildren)
    {
        if (!Active)
        {
            throw new DomainException("pregnancy.closed", "This pregnancy is archived.");
        }

        var fullList = full.Where(id => id != CarrierUserId).Distinct().ToList();
        FullViewers = fullList;
        CountdownViewers = countdown.Where(id => id != CarrierUserId && !fullList.Contains(id)).Distinct().ToList();
        ShowToChildren = showToChildren;
    }

    /// <summary>A family member left: they no longer see the pregnancy.</summary>
    public void Forget(Guid userId)
    {
        FullViewers = FullViewers.Where(id => id != userId).ToList();
        CountdownViewers = CountdownViewers.Where(id => id != userId).ToList();
    }

    /// <summary>What <paramref name="userId"/> sees; null for nothing.</summary>
    public PregnancyView? ViewOf(Guid userId) =>
        userId == CarrierUserId || FullViewers.Contains(userId) ? PregnancyView.Full
        : CountdownViewers.Contains(userId) ? PregnancyView.Countdown
        : null;

    public void Born(Guid childId, DateTimeOffset now) => Born([childId], now);

    /// <summary>Twins and more: every baby became its own child profile.</summary>
    public void Born(IReadOnlyList<Guid> childIds, DateTimeOffset now)
    {
        if (!Active)
        {
            throw new DomainException("pregnancy.already_born", "This baby was already added.");
        }

        BornAt = now;
        BornChildId = childIds[0];
        BornChildIds = [.. childIds];
    }

    /// <summary>Days until the due date; 0 on the day, negative once it has passed.</summary>
    public int DaysLeft(DateOnly today) => DueDate.DayNumber - today.DayNumber;

    /// <summary>Days since the start of the pregnancy as counted by doctors (the last period).</summary>
    public int DaysPregnant(DateOnly today) => TermDays - DaysLeft(today);

    /// <summary>Completed weeks ("24. hafta" from 24+0 to 24+6); never below 0.</summary>
    public int Week(DateOnly today) => Math.Max(0, DaysPregnant(today) / 7);

    /// <summary>1, 2 or 3: weeks 0–13, 14–27, 28 and later.</summary>
    public int Trimester(DateOnly today) => Week(today) switch
    {
        < 14 => 1,
        < 28 => 2,
        _ => 3,
    };
}
