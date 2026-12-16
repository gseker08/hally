using Hally.Domain.Common;

namespace Hally.Domain.Expecting;

/// <summary>What kind of visit a check-up is; only picks the icon and the default title.</summary>
public enum PregnancyCheckupKind
{
    Routine,
    Ultrasound,
    Test,
    Other,
}

/// <summary>
/// "Kontroller ve testler": a check-up the pregnant person (or a partner who sees everything) writes down. Hally only
/// keeps the date, reminds and lets the family say "Ben götürürüm"; it never suggests which tests to have or when.
/// Like the pregnancy it is health data: only the pregnant person and those who see everything know about it.
/// </summary>
public class PregnancyCheckup : Entity
{
    public const int MaxTitle = 80;
    public const int MaxDoctor = 80;
    public const int MaxPlace = 120;
    public const int MaxResult = 500;
    public const int MaxReminders = 3;

    /// <summary>The offsets the app offers: at the start, 1 hour, 2 hours and 1 day before.</summary>
    public static readonly int[] ReminderChoices = [0, 60, 120, 1440];

    private PregnancyCheckup() { }

    public PregnancyCheckup(Guid familyId, Guid pregnancyId, PregnancyCheckupKind kind, string title, DateTimeOffset at, string? doctor, string? place,
        IEnumerable<int> remindMinutes, Guid createdBy, DateTimeOffset now)
    {
        FamilyId = familyId;
        PregnancyId = pregnancyId;
        CreatedByUserId = createdBy;
        CreatedAt = now;
        Update(kind, title, at, doctor, place, remindMinutes);
    }

    public Guid FamilyId { get; private set; }
    public Guid PregnancyId { get; private set; }
    public PregnancyCheckupKind Kind { get; private set; }
    public string Title { get; private set; } = default!;
    public DateTimeOffset At { get; private set; }
    public string? Doctor { get; private set; }
    public string? Place { get; private set; }

    /// <summary>Minutes before <see cref="At"/> to remind ("1 gün önce + 2 sa önce").</summary>
    public List<int> RemindMinutes { get; private set; } = [];

    /// <summary>"Ben götürürüm": who takes her (someone who sees everything); null while nobody has said so.</summary>
    public Guid? DriverUserId { get; private set; }

    /// <summary>"Sonuç": what the doctor said, in her words; the photo goes to the document vault.</summary>
    public string? Result { get; private set; }

    public Guid CreatedByUserId { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }

    public void Update(PregnancyCheckupKind kind, string title, DateTimeOffset at, string? doctor, string? place, IEnumerable<int> remindMinutes)
    {
        Title = Text(title, MaxTitle) ?? throw new DomainException("checkup.title_required", "Give the check-up a name.");
        var reminders = remindMinutes.Distinct().OrderByDescending(m => m).ToList();
        if (reminders.Count > MaxReminders || reminders.Any(m => !ReminderChoices.Contains(m)))
        {
            throw new DomainException("checkup.reminders_invalid", "Choose up to three reminders.");
        }

        Kind = kind;
        At = at.ToUniversalTime();
        Doctor = Text(doctor, MaxDoctor);
        Place = Text(place, MaxPlace);
        RemindMinutes = reminders;
    }

    public void SetDriver(Guid? userId) => DriverUserId = userId;

    public void SetResult(string? result) => Result = Text(result, MaxResult);

    private static string? Text(string? value, int max)
    {
        var v = value?.Trim();
        if (string.IsNullOrEmpty(v))
        {
            return null;
        }

        return v.Length > max ? throw new DomainException("checkup.text_too_long", "This is too long.") : v;
    }
}

/// <summary>"Doktora soracaklarım": a question for a check-up, ticked when asked.</summary>
public class PregnancyCheckupQuestion : Entity
{
    public const int MaxText = 200;
    public const int MaxPerCheckup = 20;

    private PregnancyCheckupQuestion() { }

    public PregnancyCheckupQuestion(Guid familyId, Guid checkupId, string text, Guid createdBy, DateTimeOffset now)
    {
        var t = text?.Trim();
        if (string.IsNullOrEmpty(t))
        {
            throw new DomainException("question.empty", "Write the question.");
        }

        if (t.Length > MaxText)
        {
            throw new DomainException("question.too_long", "A question is at most 200 characters.");
        }

        FamilyId = familyId;
        CheckupId = checkupId;
        Text = t;
        CreatedByUserId = createdBy;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid CheckupId { get; private set; }
    public string Text { get; private set; } = default!;
    public bool Done { get; private set; }
    public Guid CreatedByUserId { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }

    public void SetDone(bool done) => Done = done;
}
