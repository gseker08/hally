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

    /// <summary>A full term is 40 weeks (280 days) from the last period.</summary>
    public const int TermDays = 280;

    /// <summary>The due date may have just passed (babies come late) but not by more than this.</summary>
    public const int MaxDaysOverdue = 42;

    private Pregnancy() { }

    public Pregnancy(Guid familyId, Guid carrierUserId, string? nickname, DateOnly dueDate, DateOnly today, DateTimeOffset now)
    {
        FamilyId = familyId;
        CarrierUserId = carrierUserId;
        CreatedAt = now;
        ConsentAt = now;
        Update(nickname, dueDate, today);
    }

    public Guid FamilyId { get; private set; }

    /// <summary>The pregnant family member; the record is theirs alone to change, share or delete.</summary>
    public Guid CarrierUserId { get; private set; }

    /// <summary>What the family calls the baby for now ("Fıstık"); optional.</summary>
    public string? Nickname { get; private set; }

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

    public void Update(string? nickname, DateOnly dueDate, DateOnly today)
    {
        nickname = string.IsNullOrWhiteSpace(nickname) ? null : nickname.Trim();
        if (nickname is { Length: > MaxNickname })
        {
            throw new DomainException("pregnancy.nickname_too_long", $"Keep the name under {MaxNickname} characters.");
        }

        if (dueDate < today.AddDays(-MaxDaysOverdue) || dueDate > today.AddDays(TermDays + 7))
        {
            throw new DomainException("pregnancy.due_date_invalid", "Check the due date.");
        }

        Nickname = nickname;
        DueDate = dueDate;
    }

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

    public void Born(Guid childId, DateTimeOffset now)
    {
        if (!Active)
        {
            throw new DomainException("pregnancy.already_born", "This baby was already added.");
        }

        BornAt = now;
        BornChildId = childId;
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
