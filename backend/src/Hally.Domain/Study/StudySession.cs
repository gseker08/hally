using Hally.Domain.Common;

namespace Hally.Domain.Study;

public enum StudyKind
{
    Homework,
    Reading,
}

public enum StudyCheckInStep
{
    None,
    Ask,
    Stop,
}

/// <summary>
/// One stretch of homework or reading for a child, started and stopped by hand. A running session has no
/// <see cref="EndedAt"/>; a child has at most one running session (a partial unique index enforces it).
/// The daily goal is a minimum ("at least 30 minutes"), unlike the screen time limit.
/// </summary>
public class StudySession : Entity
{
    /// <summary>A forgotten timer stops counting after this long.</summary>
    public static readonly TimeSpan MaxLength = TimeSpan.FromHours(4);

    private StudySession() { }

    public StudySession(Guid familyId, Guid childId, Guid userId, StudyKind kind, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        StartedByUserId = userId;
        Kind = kind;
        StartedAt = now;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public StudyKind Kind { get; private set; }
    public DateTimeOffset StartedAt { get; private set; }
    public DateTimeOffset? EndedAt { get; private set; }
    public Guid? StartedByUserId { get; private set; }
    public Guid? EndedByUserId { get; private set; }

    /// <summary>The exam this study was for ("Başlat" on a Çalışma zamanı row); its minutes add up on the exam.</summary>
    public Guid? ExamId { get; private set; }

    public void ForExam(Guid? examId) => ExamId = examId;

    /// <summary>What was read or worked on ("Küçük Prens, 20 sayfa").</summary>
    public string? Note { get; private set; }

    public bool IsRunning => EndedAt is null;

    /// <summary>Intervals the app offers for "Hâlâ okuyor mu?" (minutes).</summary>
    public static readonly int[] CheckInChoices = [20, 30, 45];

    /// <summary>After an unanswered "Hâlâ okuyor mu?", the next ask (and after the second one, the stop) comes this much later.</summary>
    public static readonly TimeSpan CheckInGrace = TimeSpan.FromMinutes(10);

    /// <summary>Unanswered asks before the timer stops by itself.</summary>
    public const int MaxUnansweredCheckIns = 2;

    /// <summary>"Hâlâ okuyor mu?" every this many minutes to whoever started the timer; null = never asks.</summary>
    public int? CheckInMinutes { get; private set; }

    /// <summary>The last "Devam ediyor" (null = not yet answered since the start).</summary>
    public DateTimeOffset? LastConfirmedAt { get; private set; }

    /// <summary>When the next ask (or, after <see cref="MaxUnansweredCheckIns"/> unanswered asks, the stop) is due.</summary>
    public DateTimeOffset? NextCheckInAt { get; private set; }

    /// <summary>Asks sent since the last answer.</summary>
    public int UnansweredCheckIns { get; private set; }

    /// <summary>Stopped by itself after unanswered asks ("Kendisi durdu").</summary>
    public bool AutoStopped { get; private set; }

    /// <summary>Turns on "Hâlâ okuyor mu?" for a running timer; null or 0 turns it off.</summary>
    public void AskEvery(int? minutes, DateTimeOffset now)
    {
        if (minutes is null or 0)
        {
            CheckInMinutes = null;
            NextCheckInAt = null;
            UnansweredCheckIns = 0;
            return;
        }

        if (!CheckInChoices.Contains(minutes.Value))
        {
            throw new DomainException("study.checkin_invalid", "Check-in interval must be 20, 30 or 45 minutes.");
        }

        CheckInMinutes = minutes;
        UnansweredCheckIns = 0;
        NextCheckInAt = (LastConfirmedAt ?? (StartedAt > now ? StartedAt : now)) + TimeSpan.FromMinutes(minutes.Value);
    }

    /// <summary>"Devam ediyor": counts on and asks again one interval later.</summary>
    public void Confirm(DateTimeOffset now)
    {
        if (!IsRunning)
        {
            throw new DomainException("study.not_running", "This timer is already stopped.");
        }

        LastConfirmedAt = now;
        UnansweredCheckIns = 0;
        NextCheckInAt = CheckInMinutes is { } m ? now + TimeSpan.FromMinutes(m) : null;
    }

    /// <summary>What the check-in job does now: nothing, ask (again), or stop.</summary>
    public StudyCheckInStep DueCheckIn(DateTimeOffset now) =>
        !IsRunning || CheckInMinutes is null || NextCheckInAt is not { } due || due > now ? StudyCheckInStep.None
        : UnansweredCheckIns >= MaxUnansweredCheckIns ? StudyCheckInStep.Stop
        : StudyCheckInStep.Ask;

    /// <summary>An ask went out; the next step comes after <see cref="CheckInGrace"/>.</summary>
    public void Asked(DateTimeOffset now)
    {
        UnansweredCheckIns++;
        NextCheckInAt = now + CheckInGrace;
    }

    /// <summary>The time the timer counts until when nobody answered: the first unanswered ask (last answer, or the
    /// start, plus one interval), never past <see cref="MaxLength"/>.</summary>
    public DateTimeOffset UnansweredEnd()
    {
        var end = (LastConfirmedAt ?? StartedAt) + TimeSpan.FromMinutes(CheckInMinutes ?? 0);
        var cap = StartedAt + MaxLength;
        return end < cap ? end : cap;
    }

    /// <summary>Nobody answered: stops at <see cref="UnansweredEnd"/>.</summary>
    public void StopUnanswered(DateTimeOffset now)
    {
        if (!IsRunning)
        {
            return;
        }

        var end = UnansweredEnd();
        EndedAt = end > now ? now : end;
        AutoStopped = true;
        NextCheckInAt = null;
    }

    public DateTimeOffset CountsUntil(DateTimeOffset now)
    {
        var end = EndedAt ?? now;
        var cap = StartedAt + MaxLength;
        return end < cap ? end : cap;
    }

    /// <summary>Running and not yet past <see cref="MaxLength"/>.</summary>
    public bool IsCounting(DateTimeOffset now) => IsRunning && CountsUntil(now) >= now;

    public void Stop(Guid? userId, string? note, DateTimeOffset now)
    {
        if (!IsRunning)
        {
            throw new DomainException("study.not_running", "This timer is already stopped.");
        }

        EndedAt = CountsUntil(now < StartedAt ? StartedAt : now);
        EndedByUserId = userId;
        NextCheckInAt = null;
        SetNote(note);
    }

    /// <summary>A finished stretch added by hand, ending now.</summary>
    public static StudySession Manual(Guid familyId, Guid childId, Guid userId, StudyKind kind, TimeSpan length, string? note, DateTimeOffset now)
    {
        if (length <= TimeSpan.Zero || length > MaxLength)
        {
            throw new DomainException("study.length_invalid", $"A manual entry must be 1-{(int)MaxLength.TotalMinutes} minutes.");
        }

        var session = new StudySession(familyId, childId, userId, kind, now - length) { EndedAt = now, EndedByUserId = userId, CreatedAt = now };
        session.SetNote(note);
        return session;
    }

    private void SetNote(string? note)
    {
        if (note is { Length: > 120 })
        {
            throw new DomainException("study.note_too_long", "Note can be up to 120 characters.");
        }

        if (!string.IsNullOrWhiteSpace(note))
        {
            Note = note.Trim();
        }
    }

    /// <summary>The part of this session that falls in [from, to).</summary>
    public TimeSpan Within(DateTimeOffset from, DateTimeOffset to, DateTimeOffset now)
    {
        var start = StartedAt > from ? StartedAt : from;
        var until = CountsUntil(now);
        var end = until < to ? until : to;
        return end > start ? end - start : TimeSpan.Zero;
    }

    /// <summary>
    /// Days in a row the goal was met, counting back from today; today counts once it is met, and an unmet today
    /// does not break the streak yet (the day is not over).
    /// </summary>
    /// <param name="metByDay">Goal met per day, oldest first, ending with today.</param>
    public static int Streak(IReadOnlyList<bool> metByDay)
    {
        var streak = 0;
        for (var i = metByDay.Count - 1; i >= 0; i--)
        {
            if (metByDay[i])
            {
                streak++;
            }
            else if (i != metByDay.Count - 1)
            {
                break;
            }
        }

        return streak;
    }
}
