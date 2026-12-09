using Hally.Domain.Common;

namespace Hally.Domain.Mood;

public enum Mood
{
    Great,
    Good,
    Okay,
    Sad,
    Angry,
    Tired,

    /// <summary>"İyi değilim" on a relative's Kolay mod phone (relatives answer Good, Okay or Unwell).</summary>
    Unwell,
}

/// <summary>Why the child feels so (optional, any number).</summary>
public enum MoodReason
{
    Friends,
    School,
    Home,
    Play,

    // A relative's reasons after "İyi değilim": "Ağrım var", "Yorgunum", "Canım sıkkın", "Yalnızım".
    Pain,
    Tired,
    Down,
    Lonely,
}

/// <summary>
/// The daily "Bugün nasılsın?" answer: a child's from child mode, or a relative's from Kolay mod. One per person per day
/// (answering again changes it). A child's is seen only by parents; a relative's by parents and family members allowed to see
/// health data. Deleted after <see cref="RetentionDays"/> days. Not a medical assessment.
/// </summary>
public class MoodCheck : Entity
{
    public const int RetentionDays = 90;

    private MoodCheck() { }

    public MoodCheck(Guid familyId, Guid childId, DateOnly day, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        Day = day;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public DateOnly Day { get; private set; }
    public Mood Mood { get; private set; }
    public List<MoodReason> Reasons { get; private set; } = [];

    /// <summary>When the answer was last given or changed (null on answers saved before this was kept).</summary>
    public DateTimeOffset? AnsweredAt { get; private set; }

    public static readonly Mood[] ElderMoods = [Mood.Good, Mood.Okay, Mood.Unwell];
    public static readonly MoodReason[] ElderReasons = [MoodReason.Pain, MoodReason.Tired, MoodReason.Down, MoodReason.Lonely];
    public static readonly MoodReason[] ChildReasons = [MoodReason.Friends, MoodReason.School, MoodReason.Home, MoodReason.Play];

    public static bool IsHard(Mood mood) => mood is Mood.Sad or Mood.Angry or Mood.Unwell;

    public void Answer(Mood mood, IEnumerable<MoodReason> reasons)
    {
        Mood = mood;
        Reasons = reasons.Distinct().OrderBy(r => r).ToList();
    }

    public void Answer(Mood mood, IEnumerable<MoodReason> reasons, DateTimeOffset now)
    {
        Answer(mood, reasons);
        AnsweredAt = now;
    }
}
