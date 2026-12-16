using Hally.Domain.Common;

namespace Hally.Domain.Expecting;

/// <summary>
/// "Yardım listesi": a concrete thing the family can take off the pregnant person's hands ("Cuma akşam yemeği",
/// "Perşembe sabah Ela'yı okula bırak"). Everyone who sees the pregnancy, the countdown included, sees the list and
/// says "Ben alırım"; nothing about her health is on it. It carries on after the birth.
/// </summary>
public class PregnancyHelp : Entity
{
    public const int MaxText = 80;
    public const int MaxOpen = 50;

    private PregnancyHelp() { }

    public PregnancyHelp(Guid familyId, Guid pregnancyId, string text, DateOnly? day, Guid createdBy, DateTimeOffset now)
    {
        FamilyId = familyId;
        PregnancyId = pregnancyId;
        CreatedByUserId = createdBy;
        CreatedAt = now;
        Update(text, day);
    }

    public Guid FamilyId { get; private set; }
    public Guid PregnancyId { get; private set; }
    public string Text { get; private set; } = default!;

    /// <summary>The day it is for, when it has one.</summary>
    public DateOnly? Day { get; private set; }

    /// <summary>"Ben alırım": who takes it; null while it is free.</summary>
    public Guid? ClaimedByUserId { get; private set; }

    public bool Done { get; private set; }
    public DateTimeOffset? DoneAt { get; private set; }
    public Guid CreatedByUserId { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }

    public void Update(string text, DateOnly? day)
    {
        var t = (text ?? "").Trim();
        if (t.Length is 0 or > MaxText)
        {
            throw new DomainException("help.text_invalid", $"Write 1-{MaxText} characters.");
        }

        Text = t;
        Day = day;
    }

    public void Claim(Guid? userId) => ClaimedByUserId = userId;

    public void Finish(bool done, DateTimeOffset now)
    {
        Done = done;
        DoneAt = done ? now : null;
    }
}

/// <summary>How the pregnant person feels today ("Nasılsın?"). Not a medical assessment.</summary>
public enum PregnancyFeelingKind
{
    Fine,
    Tired,
    NeedSupport,
}

/// <summary>
/// "Nasılsın?": one answer a day, seen only by the pregnant person herself. When she answers "Destek lazım" and
/// chooses to, those she shares everything with get a calm note, without any detail. Kept for
/// <see cref="RetentionDays"/> days.
/// </summary>
public class PregnancyFeeling : Entity
{
    public const int RetentionDays = 90;

    private PregnancyFeeling() { }

    public PregnancyFeeling(Guid familyId, Guid pregnancyId, DateOnly day, DateTimeOffset now)
    {
        FamilyId = familyId;
        PregnancyId = pregnancyId;
        Day = day;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid PregnancyId { get; private set; }
    public DateOnly Day { get; private set; }
    public PregnancyFeelingKind Feeling { get; private set; }

    /// <summary>She let her partner know (only with <see cref="PregnancyFeelingKind.NeedSupport"/>).</summary>
    public bool Told { get; private set; }

    public DateTimeOffset CreatedAt { get; private set; }

    public void Answer(PregnancyFeelingKind feeling, bool tell)
    {
        Feeling = feeling;
        Told = tell && feeling == PregnancyFeelingKind.NeedSupport;
    }
}
