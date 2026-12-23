using Hally.Domain.Common;

namespace Hally.Domain.Notifications;

public enum ReminderTarget
{
    Task,
    Event,

    /// <summary>A "Bebek bekliyorum" check-up: only the pregnant person and those who see everything hear it.</summary>
    PregnancyCheckup,
}

public enum ReminderStatus
{
    Scheduled,
    Sent,
    Cancelled,
}

/// <summary>A point in time at which Hally nudges one adult (or every adult) about a task or event.
/// Reminders are evaluated lazily: if the target is done, cancelled or deleted when the reminder fires,
/// the reminder is cancelled instead of sent.</summary>
public class Reminder : Entity
{
    public const int MaxPerTarget = 5;

    private Reminder() { }

    public Reminder(Guid familyId, Guid createdByUserId, ReminderTarget target, Guid targetId, Guid? recipientUserId, DateTimeOffset fireAt, DateTimeOffset now)
    {
        var at = fireAt.ToUniversalTime();
        if (at < now.AddMinutes(-1))
        {
            throw new DomainException("reminder.in_past", "A reminder must be in the future.");
        }

        if (at > now.AddDays(400))
        {
            throw new DomainException("reminder.too_far", "A reminder can be at most 400 days ahead.");
        }

        FamilyId = familyId;
        CreatedByUserId = createdByUserId;
        Target = target;
        TargetId = targetId;
        RecipientUserId = recipientUserId;
        FireAt = at;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid CreatedByUserId { get; private set; }
    public ReminderTarget Target { get; private set; }
    public Guid TargetId { get; private set; }

    /// <summary>Null means every adult in the family.</summary>
    public Guid? RecipientUserId { get; private set; }

    public DateTimeOffset FireAt { get; private set; }
    public ReminderStatus Status { get; private set; } = ReminderStatus.Scheduled;
    public DateTimeOffset? SentAt { get; private set; }

    public void MarkSent(DateTimeOffset now)
    {
        if (Status != ReminderStatus.Scheduled)
        {
            return;
        }

        Status = ReminderStatus.Sent;
        SentAt = now;
    }

    public void Cancel()
    {
        if (Status == ReminderStatus.Scheduled)
        {
            Status = ReminderStatus.Cancelled;
        }
    }
}

/// <summary>A push-capable device of a user. Tokens are rotated by the OS, so the token is the identity.</summary>
public class Device : Entity
{
    private Device() { }

    public Device(Guid userId, string platform, string token, DateTimeOffset now)
    {
        if (platform is not ("android" or "ios"))
        {
            throw new DomainException("device.platform_invalid", "Platform must be 'android' or 'ios'.");
        }

        if (string.IsNullOrWhiteSpace(token) || token.Length > 512)
        {
            throw new DomainException("device.token_invalid", "Push token must be 1-512 characters.");
        }

        UserId = userId;
        Platform = platform;
        Token = token.Trim();
        LastSeenAt = now;
    }

    public Guid UserId { get; private set; }
    public string Platform { get; private set; } = default!;
    public string Token { get; private set; } = default!;
    public DateTimeOffset LastSeenAt { get; private set; }

    /// <summary>iPhone only: the PushKit VoIP token of the same phone. A call rings through it with CallKit, also when
    /// the app is closed. Null on Android and on app versions without CallKit.</summary>
    public string? VoipToken { get; private set; }

    public void Touch(Guid userId, DateTimeOffset now)
    {
        UserId = userId; // a token moves with the device when another user signs in
        LastSeenAt = now;
    }

    public void SetVoipToken(string? token) =>
        VoipToken = Platform == "ios" && !string.IsNullOrWhiteSpace(token) && token.Trim().Length <= 200 ? token.Trim() : null;
}

public enum NotificationKind
{
    Reminder,
    EveningPrep,
    ScreenTimeGoal,
    MedicationDue,
    StudyGoal,

    /// <summary>Child mode: the child marked something done and it waits for a parent.</summary>
    ChildClaim,

    /// <summary>Child mode: the child asks for more screen time.</summary>
    ChildTimeRequest,

    /// <summary>Child mode: the child spent cherries on a reward.</summary>
    ChildReward,

    /// <summary>Child mode: a phone left child mode with the parents' PIN.</summary>
    ChildDeviceExited,

    /// <summary>A caregiver ended the day with a handoff report.</summary>
    HandoffReport,

    /// <summary>A parent thanked the caregiver for a handoff report.</summary>
    HandoffThanks,

    /// <summary>The family reached its weekly cherry goal.</summary>
    FamilyGoalReached,

    /// <summary>A child finished the bedtime routine ("Ela yatağında").</summary>
    BedtimeDone,

    /// <summary>Child mode: the child asks for something ("Arkadaşıma gidebilir miyim?"); Evet/Hayır on the notification.</summary>
    ChildAsk,

    /// <summary>The other parent answered a child's request first.</summary>
    ChildAskAnswered,

    /// <summary>A child asks to turn cherries into pocket money ("Harçlığa çevir").</summary>
    AllowanceRequest,

    /// <summary>The daily "Sabah özeti" at the time the user chose; opens the spoken summary.</summary>
    MorningBriefing,

    /// <summary>"Çalışma zamanı": evenings before a child's exam (target = the exam).</summary>
    ExamStudy,

    /// <summary>Exam day evening: "Nasıl geçti?" (target = the exam).</summary>
    ExamResult,

    /// <summary>"🎒 Yarın çantaya": the evening before a school day (target = the child).</summary>
    SchoolBag,

    /// <summary>"Haftanın özeti": the weekly family report (Sunday evening or Monday morning).</summary>
    WeeklyReport,

    /// <summary>"🏫 Okul: Deniz vardı" (target = the place).</summary>
    PlaceArrived,

    /// <summary>"🏠 Ev: Murat çıktı" (target = the place).</summary>
    PlaceLeft,

    /// <summary>A caregiver's access ended (planned departure, end date, removal or leaving): what was handed over.</summary>
    CaregiverLeft,

    /// <summary>"Özel gün": a birthday or anniversary a week before, the day before or on the day (target = the day).</summary>
    SpecialDay,

    /// <summary>"Yarın 09:30 yüzme dersi: götüren yok": the evening before, a child's event has no driver (target = the event).</summary>
    RideMissing,

    /// <summary>"Güler götürecek": someone took on a drop-off or pick-up (target = the event).</summary>
    RideClaimed,

    /// <summary>"Yarın için hazırla": the evening before, tomorrow's open packing lists and school bags in one note.</summary>
    PrepListsEvening,

    /// <summary>"🏊 Yüzme çantası hazır": a packing list was finished (target = the list).</summary>
    PrepListDone,

    /// <summary>"Ela'nın tabletine yeni uygulama: Roblox": blocked until a parent decides (target = the child).</summary>
    ChildAppInstalled,
    /// <summary>"🪪 Kimlik kartı: 30 gün sonra doluyor": a vault document expires within a month (target = the document).</summary>
    VaultExpiring,

    /// <summary>"Ela'nın tabletinde koruma kapandı": the site filter or the uninstall protection was turned off on a
    /// child's device (target = the child).</summary>
    ChildProtectionOff,

    /// <summary>A planned dose ("Akşam 20:00") was not marked 30 minutes after its time (target = the medication).</summary>
    MedicationMissed,

    /// <summary>"Beloc 6 günlük kaldı": the counted box is running out (target = the medication).</summary>
    MedicationRefill,

    /// <summary>"Ayten · Tansiyon 152/90": a reading outside the family's range (target = the person).</summary>
    MeasurementAlert,

    /// <summary>"Annem yardım istiyor": rings every adult's phone like an alarm (target = the help call).</summary>
    HelpCall,

    /// <summary>"Güler ilgileniyor": someone took the help call; other phones stop ringing (target = the help call).</summary>
    HelpHandled,

    /// <summary>"Annem bugün İyiyim demedi" 30 minutes after the check-in time (target = the person).</summary>
    CheckInMissed,

    /// <summary>"Bugün Annemi arama sırası sende" on a rota day (target = the person).</summary>
    VisitTurn,

    /// <summary>"Annemi 7 gündür ziyaret eden olmadı" (target = the person).</summary>
    VisitOverdue,

    /// <summary>"Hally Plus denemen 2 gün sonra bitiyor": to the parent who started the store trial.</summary>
    TrialEnding,

    /// <summary>"Kaya ailesi davetinle katıldı: ikinize 1 ay Plus": to the inviting family's parents.</summary>
    ReferralJoined,

    /// <summary>"Ayşe bir öneri gönderdi": a caregiver's suggestion waits for a parent (target = the child).</summary>
    ChangeProposed,

    /// <summary>"Güler onayladı" / "onaylamadı": a parent decided on the caregiver's suggestion.</summary>
    ChangeDecided,

    /// <summary>"Hatice sağlık bilgilerinin tutulmasını onaylamadı": a relative said "Hayır" on their Easy mode phone (target = the relative).</summary>
    ConsentDeclined,

    /// <summary>"Hatice sağlık bilgilerinin tutulmasını onayladı" (target = the relative).</summary>
    ConsentGiven,

    /// <summary>"Elif hâlâ okuyor mu?" with Devam ediyor / Bitir: to whoever started the homework/reading timer (target = the child).</summary>
    StudyCheckIn,

    /// <summary>"Elif'in sayacı durdu": nobody answered the check-ins, so the timer stopped by itself (target = the child).</summary>
    StudyAutoStopped,

    /// <summary>"Babam bugün iyi hissetmiyor": a relative answered "İyi değilim" in Kolay mod; orange, never an alarm
    /// (target = the person). Only to adults allowed to see health data.</summary>
    ElderUnwell,

    /// <summary>A parent paused ("Ara ver") or turned back on a child's or relative's profile.</summary>
    ProfilePaused,

    /// <summary>"Fıstık ilk kez kıpırdadı!" to the people the pregnant person shares everything with (target = the pregnancy).</summary>
    PregnancyFirstKick,

    /// <summary>"Mert de hissetti" to the pregnant person (target = the pregnancy).</summary>
    PregnancyFeltToo,

    /// <summary>"Mert seni götürecek": someone claimed the ride to a check-up (target = the pregnancy).</summary>
    PregnancyRide,

    /// <summary>A check-up reminder ("Şeker yükleme testi, yarın 09:00"; target = the pregnancy).</summary>
    PregnancyCheckup,

    /// <summary>"Güler sana bir hazırlık işi verdi: Ana kucağı" (target = the pregnancy).</summary>
    PregnancyPrep,

    /// <summary>"Güler yardım listesine ekledi: Cuma akşam yemeği" to everyone who sees the pregnancy (target = the pregnancy).</summary>
    PregnancyHelp,

    /// <summary>"Zeynep üstlendi: Cuma akşam yemeği" to the pregnant person (target = the pregnancy).</summary>
    PregnancyHelpTaken,

    /// <summary>"Güler bugün biraz desteğe ihtiyaç duyuyor" to those she shares everything with (target = the pregnancy).</summary>
    PregnancySupport,

    /// <summary>"Yarın aşı var": a planned vaccine (date from the doctor's card) is due tomorrow.</summary>
    VaccineDue,

    /// <summary>"Bu gece sıra sende": the evening reminder of the night rota.</summary>
    NightTurn,

    /// <summary>"Mert bu geceyi sana devretti" after "Değiş".</summary>
    NightSwap,

    /// <summary>"İsim bulalım": a name everyone who votes liked ("Eşleşme: Defne"); target = the pregnancy.</summary>
    PregnancyNameMatch,

    /// <summary>"Hasan bir şey istedi: Bez" with "Ben alırım": a relative added a need on Kolay mod (target = the first item).</summary>
    ElderNeedAdded,

    /// <summary>"Mert alıyor: Bez": someone took a relative's need; the others' "kim alacak?" clears (target = the item).</summary>
    ElderNeedTaken,

    /// <summary>"Hasan'ın istediği Ekmek'i alan yok": orange, once per item (target = the item).</summary>
    ElderNeedOpen,

    /// <summary>"Ela: cihaza ulaşılamıyor": a child's locked device went quiet, lost Hally or its Screen Time access
    /// (target = the child).</summary>
    ChildDeviceSilent,
}

/// <summary>An in-app inbox entry; the same content is pushed to the user's devices.
/// <see cref="DedupKey"/> makes job reruns safe: one entry per reminder/recipient or per prep day/recipient.</summary>
public class Notification : Entity
{
    private Notification() { }

    public Notification(Guid userId, Guid familyId, NotificationKind kind, string title, string body, ReminderTarget? targetKind, Guid? targetId, string dedupKey, DateTimeOffset now)
    {
        UserId = userId;
        FamilyId = familyId;
        Kind = kind;
        Title = title.Length > 200 ? title[..200] : title;
        Body = body.Length > 1000 ? body[..1000] : body;
        TargetKind = targetKind;
        TargetId = targetId;
        DedupKey = dedupKey;
        CreatedAt = now;
    }

    public Guid UserId { get; private set; }
    public Guid FamilyId { get; private set; }
    public NotificationKind Kind { get; private set; }
    public string Title { get; private set; } = default!;
    public string Body { get; private set; } = default!;
    public ReminderTarget? TargetKind { get; private set; }
    public Guid? TargetId { get; private set; }
    public string DedupKey { get; private set; } = default!;
    public DateTimeOffset? ReadAt { get; private set; }

    public void MarkRead(DateTimeOffset now) => ReadAt ??= now;
}
