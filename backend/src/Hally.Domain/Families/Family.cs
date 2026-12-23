using Hally.Domain.Common;

namespace Hally.Domain.Families;

public class Family : Entity
{
    /// <summary>Parents (mother, father or another parent figure). Caregivers are counted separately.</summary>
    public const int MaxAdults = 6;

    /// <summary>Caregivers and relatives (grandparents, aunts…) together.</summary>
    public const int MaxCaregivers = 8;

    private readonly List<FamilyMember> _members = [];
    private readonly List<Child> _children = [];

    private Family() { }

    public Family(string name, string timeZoneId, Guid ownerUserId)
    {
        Rename(name);
        SetTimeZone(timeZoneId);
        _members.Add(new FamilyMember(Id, ownerUserId, FamilyRole.Owner));
    }

    public string Name { get; private set; } = default!;
    public string TimeZoneId { get; private set; } = FamilyTimeZone.Default;
    public IReadOnlyCollection<FamilyMember> Members => _members;

    /// <summary>Child mode: a chore or habit the child marks done gives cherries only after a parent approves it.</summary>
    public bool RequireChildApproval { get; private set; } = true;

    public void SetChildApproval(bool required) => RequireChildApproval = required;

    /// <summary>Calls and messages: a caregiver may call and message the children's phones (child mode), and the children them.
    /// Off by default: caregivers reach parents only.</summary>
    public bool CaregiverCanCallChildren { get; private set; }

    /// <summary>Calls: children's phones do not ring 22:00–07:00 family time.</summary>
    public bool ChildCallQuietHours { get; private set; } = true;

    public static readonly TimeOnly ChildQuietFrom = new(22, 0);
    public static readonly TimeOnly ChildQuietUntil = new(7, 0);

    /// <summary>Messages: children with a paired phone may write to each other (1:1 and the "Kardeşler" group). On by default;
    /// the parents can read these chats.</summary>
    public bool SiblingChat { get; private set; } = true;

    public void SetCallSettings(bool caregiverCanCallChildren, bool childQuietHours, bool? siblingChat = null)
    {
        CaregiverCanCallChildren = caregiverCanCallChildren;
        ChildCallQuietHours = childQuietHours;
        SiblingChat = siblingChat ?? SiblingChat;
    }

    /// <summary>Whether an adult and a child may call and message each other (both directions). Parents always; a family
    /// member (kinship) the children in their scope; a paid caregiver the children in their scope only when
    /// <see cref="CaregiverCanCallChildren"/> is on. Nobody whose access ended.</summary>
    public static bool MayReachChild(FamilyMember member, Guid childId, bool caregiverCanCallChildren, DateTimeOffset now)
    {
        if (!member.HasAccess(now))
        {
            return false;
        }

        if (member.IsParent)
        {
            return true;
        }

        var inScope = member.ChildIds.Count == 0 || member.ChildIds.Contains(childId);
        return inScope && (member.IsRelative || caregiverCanCallChildren);
    }

    public bool MayReachChild(FamilyMember member, Guid childId, DateTimeOffset now) => MayReachChild(member, childId, CaregiverCanCallChildren, now);

    public bool InChildQuietHours(DateTimeOffset utc)
    {
        if (!ChildCallQuietHours)
        {
            return false;
        }

        var local = TimeOnly.FromDateTime(FamilyTimeZone.ToFamilyTime(utc, TimeZoneId).DateTime);
        return local >= ChildQuietFrom || local < ChildQuietUntil;
    }

    /// <summary>Child mode: the parents' four-digit PIN that takes a child's phone out of child mode (salted PBKDF2;
    /// null = not set, then only a parent's phone can unpair it).</summary>
    public string? ChildExitPinHash { get; private set; }

    public void SetChildExitPin(string? hash) => ChildExitPinHash = hash;

    /// <summary>The parents changed the "Bir şey iste" list, so an empty list stays empty (no defaults again).</summary>
    public bool AskPresetsEdited { get; private set; }

    public void MarkAskPresetsEdited() => AskPresetsEdited = true;

    /// <summary>The city whose weather picks screen-free ideas (indoors when it rains). Optional; only the city is
    /// stored, rounded to about 10 km, never a home address.</summary>
    public string? WeatherPlace { get; private set; }
    public double? WeatherLatitude { get; private set; }
    public double? WeatherLongitude { get; private set; }

    public void SetWeatherPlace(string? name, double? latitude, double? longitude)
    {
        if (string.IsNullOrWhiteSpace(name))
        {
            (WeatherPlace, WeatherLatitude, WeatherLongitude) = (null, null, null);
            return;
        }

        if (name.Trim().Length > 80 || latitude is not (>= -90 and <= 90) || longitude is not (>= -180 and <= 180))
        {
            throw new DomainException("family.weather_place_invalid", "Pick a city from the list.");
        }

        (WeatherPlace, WeatherLatitude, WeatherLongitude) = (name.Trim(), Math.Round(latitude.Value, 1), Math.Round(longitude.Value, 1));
    }
    public IReadOnlyCollection<Child> Children => _children;

    public void Rename(string name)
    {
        if (string.IsNullOrWhiteSpace(name) || name.Trim().Length > 80)
        {
            throw new DomainException("family.name_invalid", "Family name must be 1-80 characters.");
        }

        Name = name.Trim();
    }

    public void SetTimeZone(string timeZoneId)
    {
        if (!FamilyTimeZone.IsValid(timeZoneId))
        {
            throw new DomainException("family.timezone_invalid", $"Unknown IANA time zone '{timeZoneId}'.");
        }

        TimeZoneId = timeZoneId;
    }

    /// <summary>"Arkadaş aileni davet et" code (see Billing.Referral); made the first time a parent opens the invite page.</summary>
    public string? ReferralCode { get; private set; }

    public void SetReferralCode(string code) => ReferralCode ??= code;

    /// <summary>Storage key of the encrypted family profile (set by a parent) photo, or null when there is none.</summary>
    public string? PhotoKey { get; private set; }
    public string? PhotoContentType { get; private set; }

    /// <summary>When the photo last changed; part of the photo URL so apps fetch a new one after a change.</summary>
    public DateTimeOffset? PhotoUpdatedAt { get; private set; }

    /// <summary>Sets the photo and returns the key of the one it replaces (to delete), if any.</summary>
    public string? SetPhoto(string key, string contentType, DateTimeOffset now)
    {
        var old = PhotoKey;
        PhotoKey = key;
        PhotoContentType = contentType;
        PhotoUpdatedAt = now;
        return old;
    }

    /// <summary>Removes the photo and returns its key (to delete), if there was one.</summary>
    public string? RemovePhoto()
    {
        var old = PhotoKey;
        PhotoKey = null;
        PhotoContentType = null;
        PhotoUpdatedAt = null;
        return old;
    }

    public bool IsMember(Guid userId) => _members.Any(m => m.UserId == userId);

    public FamilyMember? MemberOf(Guid userId) => _members.FirstOrDefault(m => m.UserId == userId);

    /// <summary>True when no other parent would remain after this user leaves.</summary>
    public bool IsLastParent(Guid userId) => !_members.Any(m => m.IsParent && m.UserId != userId);

    public FamilyMember AddAdult(Guid userId) => AddMember(userId, FamilyRole.Adult);

    /// <summary>Adds a parent (<see cref="FamilyRole.Adult"/>) or a <see cref="FamilyRole.Caregiver"/>. A user who is
    /// already a member keeps their current role.</summary>
    public FamilyMember AddMember(Guid userId, FamilyRole role)
    {
        if (role == FamilyRole.Owner)
        {
            throw new ArgumentException("The owner is set when the family is created.", nameof(role));
        }

        var existing = _members.FirstOrDefault(m => m.UserId == userId);
        if (existing is not null)
        {
            return existing;
        }

        if (role == FamilyRole.Caregiver)
        {
            if (_members.Count(m => m.Role == FamilyRole.Caregiver) >= MaxCaregivers)
            {
                throw new DomainException("family.caregiver_limit", $"A family can have at most {MaxCaregivers} caregivers.");
            }
        }
        else if (_members.Count(m => m.IsParent) >= MaxAdults)
        {
            throw new DomainException("family.adult_limit", $"A family can have at most {MaxAdults} adults.");
        }

        var member = new FamilyMember(Id, userId, role);
        _members.Add(member);
        return member;
    }

    /// <summary>Removes a member (leaving or deleting their account). If the owner leaves, the longest-standing
    /// remaining parent becomes owner. Callers delete the whole family instead when the last parent leaves
    /// (see <see cref="IsLastParent"/>): a caregiver never keeps a family on their own. Returns false when the user was not a member.</summary>
    public bool RemoveMember(Guid userId)
    {
        var member = _members.FirstOrDefault(m => m.UserId == userId);
        if (member is null)
        {
            return false;
        }

        _members.Remove(member);
        if (member.Role == FamilyRole.Owner && _members.Any(m => m.IsParent) && _members.All(m => m.Role != FamilyRole.Owner))
        {
            _members.Where(m => m.IsParent).OrderBy(m => m.CreatedAt).First().Promote();
        }

        return true;
    }

    public const int MaxChildren = 10;

    /// <summary>"Yakınım" profiles (an elderly parent or grandparent the family looks after), counted apart from children.</summary>
    public const int MaxElders = 4;

    /// <summary>Setup wizard "Hally ile kime bakıyorsun?": the family looks after children. Shapes the app, never hides data.</summary>
    public bool CaresForChildren { get; private set; } = true;

    /// <summary>Setup wizard: the family looks after an elderly relative ("Yakınım").</summary>
    public bool CaresForElders { get; private set; }

    public void SetCareFor(bool children, bool elders)
    {
        if (!children && !elders)
        {
            throw new DomainException("family.care_for_invalid", "Choose children, a relative or both.");
        }

        CaresForChildren = children;
        CaresForElders = elders;
    }

    /// <summary>Adds a child. Without a colour, the first palette colour no sibling uses yet is picked.</summary>
    public Child AddChild(string firstName, int? birthYear, string? color = null) => AddPerson(firstName, birthYear, color, CareKind.Child, null, null);

    /// <summary>Adds a "Yakınım" profile. <paramref name="consentAt"/> records that the relative knows and agreed to their
    /// health data being kept (KVKK explicit consent); it is required.</summary>
    /// <param name="relationOf">The family member <paramref name="relation"/> is about ("Annem" is their mother).</param>
    /// <param name="selfConsent">The relative answers on their own Easy mode phone instead (pending until then).</param>
    public Child AddElder(string firstName, int? birthYear, ElderRelation relation, DateTimeOffset? consentAt, string? color = null,
        Guid? relationOf = null, bool selfConsent = false)
    {
        if (consentAt is null && !selfConsent)
        {
            throw new DomainException("elder.consent_required", "Confirm that your relative knows and agreed.");
        }

        var elder = AddPerson(firstName, birthYear, color, CareKind.Elder, relation, selfConsent ? null : consentAt);
        elder.RelationOf = relationOf;
        if (selfConsent)
        {
            elder.ConsentPending = true;
        }
        else
        {
            elder.ConsentMode = HealthConsentMode.ElderAttested;
            elder.ConsentByUserId = relationOf;
        }

        return elder;
    }

    private Child AddPerson(string firstName, int? birthYear, string? color, CareKind kind, ElderRelation? relation, DateTimeOffset? consentAt)
    {
        if (kind == CareKind.Child && _children.Count(c => c.Kind == CareKind.Child) >= MaxChildren)
        {
            throw new DomainException("family.child_limit", $"A family can have at most {MaxChildren} children.");
        }

        if (kind == CareKind.Elder && _children.Count(c => c.Kind == CareKind.Elder) >= MaxElders)
        {
            throw new DomainException("family.elder_limit", $"A family can look after at most {MaxElders} relatives.");
        }

        var used = _children.Select(c => c.Color).ToHashSet();
        var child = new Child(Id, firstName, birthYear,
            color ?? ChildColors.All.FirstOrDefault(c => !used.Contains(c)) ?? ChildColors.All[_children.Count % ChildColors.All.Count], kind, relation, consentAt);
        _children.Add(child);
        return child;
    }

    public bool RemoveChild(Guid childId) => _children.RemoveAll(c => c.Id == childId) > 0;
}

/// <summary>A member's role. <see cref="Owner"/> and <see cref="Adult"/> are both parents with equal rights (the owner
/// is only who created the family). A <see cref="Caregiver"/> (nanny, grandparent) helps with the day-to-day but
/// cannot manage the family, billing, expenses or health records.</summary>
/// <summary>How a relative is related to the children. Shown instead of "Bakıcı".</summary>
public enum Kinship
{
    /// <summary>Babaanne (father's mother).</summary>
    PaternalGrandmother = 1,

    /// <summary>Anneanne (mother's mother).</summary>
    MaternalGrandmother = 2,

    /// <summary>Dede.</summary>
    Grandfather = 3,

    /// <summary>Teyze (mother's sister).</summary>
    MaternalAunt = 4,

    /// <summary>Hala (father's sister).</summary>
    PaternalAunt = 5,

    /// <summary>Amca (father's brother).</summary>
    PaternalUncle = 6,

    /// <summary>Dayı (mother's brother).</summary>
    MaternalUncle = 7,

    /// <summary>Another relative or family friend.</summary>
    Other = 99,
}

public enum FamilyRole
{
    Owner = 1,
    Adult = 2,
    Caregiver = 3,
}

public class FamilyMember : Entity
{
    private FamilyMember() { }

    internal FamilyMember(Guid familyId, Guid userId, FamilyRole role)
    {
        FamilyId = familyId;
        UserId = userId;
        Role = role;
    }

    public Guid FamilyId { get; private set; }
    public Guid UserId { get; private set; }
    public FamilyRole Role { get; private set; }

    public bool IsParent => Role is FamilyRole.Owner or FamilyRole.Adult;

    /// <summary>Caregivers only: when their access ends (null = until a parent removes them).</summary>
    public DateTimeOffset? AccessUntil { get; private set; }

    /// <summary>Caregivers only: the children they look after. Empty means every child in the family.</summary>
    public List<Guid> ChildIds { get; private set; } = [];

    /// <summary>Caregivers only: may read the health card (allergies, vaccines, growth). Health data is special-category
    /// personal data under KVKK, so this is off unless a parent turns it on.</summary>
    public bool CanSeeHealth { get; private set; }

    /// <summary>Caregivers only: may suggest new or changed timetable, exam, habit, task and chore records. Every
    /// suggestion still waits for a parent ("Onay bekliyor"). On unless a parent turns it off.</summary>
    public bool CanPropose { get; private set; } = true;

    /// <summary>Caregivers only: may also suggest deleting such records. Off unless a parent turns it on.</summary>
    public bool CanProposeDelete { get; private set; }

    /// <summary>Caregivers only: set for a relative ("Aile üyesi": babaanne, dede…), null for a hired caregiver.
    /// Relatives have the same rights as caregivers; apps show the kinship instead of "Bakıcı" and skip the departure flow.</summary>
    public Kinship? Kinship { get; private set; }

    public bool IsRelative => Role == FamilyRole.Caregiver && Kinship is not null;

    /// <summary>Caregivers only: a parent planned their departure ("Ayrılık planla"); <see cref="AccessUntil"/> is the end of the last day.</summary>
    public bool Departing { get; private set; }

    /// <summary>Departing caregivers: ask for a last "Günü bitir" report on the last day.</summary>
    public bool AskHandoff { get; private set; }

    /// <summary>Departing caregivers: ask for a "Bilmeniz gerekenler" note on the last day.</summary>
    public bool AskNote { get; private set; }

    /// <summary>Plans a caregiver's departure: access ends at <paramref name="until"/> (end of the last day).</summary>
    public void PlanDeparture(DateTimeOffset until, bool askHandoff, bool askNote)
    {
        if (Role != FamilyRole.Caregiver)
        {
            throw new DomainException("member.not_caregiver", "Only a caregiver's departure can be planned.");
        }

        AccessUntil = until;
        Departing = true;
        AskHandoff = askHandoff;
        AskNote = askNote;
    }

    /// <summary>Calls the departure off; access no longer ends.</summary>
    public void CancelDeparture()
    {
        if (Departing)
        {
            AccessUntil = null;
        }

        Departing = false;
        AskHandoff = false;
        AskNote = false;
    }

    public bool HasAccess(DateTimeOffset now) => AccessUntil is not { } until || until > now;

    /// <summary>Storage key of the encrypted member's own profile (kept per family, so it leaves with them) photo, or null when there is none.</summary>
    public string? PhotoKey { get; private set; }
    public string? PhotoContentType { get; private set; }

    /// <summary>When the photo last changed; part of the photo URL so apps fetch a new one after a change.</summary>
    public DateTimeOffset? PhotoUpdatedAt { get; private set; }

    /// <summary>Sets the photo and returns the key of the one it replaces (to delete), if any. A new photo replaces a drawn
    /// look too: the family card and avatars show the look first, so the photo would stay hidden behind it.</summary>
    public string? SetPhoto(string key, string contentType, DateTimeOffset now)
    {
        var old = PhotoKey;
        PhotoKey = key;
        PhotoContentType = contentType;
        PhotoUpdatedAt = now;
        Look = null;
        return old;
    }

    /// <summary>Removes the photo and returns its key (to delete), if there was one.</summary>
    public string? RemovePhoto()
    {
        var old = PhotoKey;
        PhotoKey = null;
        PhotoContentType = null;
        PhotoUpdatedAt = null;
        return old;
    }

    /// <summary>The drawn avatar chosen in "Profil görünümü" (<see cref="AvatarLook"/>, e.g. "woman:powder"), or null for the
    /// default drawing. A photo, when there is one, is shown instead.</summary>
    public string? Look { get; private set; }

    /// <summary>Sets or clears (null) the drawn avatar; throws on an unknown drawing or background.</summary>
    public void SetLook(string? look) => Look = AvatarLook.Normalize(look);

    /// <summary>Sets what a caregiver can reach. Parents always see everything.</summary>
    public void SetCaregiverAccess(CaregiverAccess access)
    {
        if (Role != FamilyRole.Caregiver)
        {
            throw new DomainException("member.not_caregiver", "Only a caregiver's access can be limited.");
        }

        // Setting a different end date by hand (or none) replaces a planned departure.
        if (Departing && access.Until != AccessUntil)
        {
            CancelDeparture();
        }

        AccessUntil = access.Until;
        ChildIds = access.ChildIds.Distinct().ToList();
        CanSeeHealth = access.CanSeeHealth;
        Kinship = access.Kinship;
        CanPropose = access.CanPropose;
        CanProposeDelete = access.CanProposeDelete;
    }

    internal void Promote() => Role = FamilyRole.Owner;

    /// <summary>"Sabah özeti": a family-local time for a daily notification that opens the spoken summary; null is off.</summary>
    public TimeOnly? BriefingTime { get; private set; }

    /// <summary>The family-local day the morning summary was last sent, so it goes once a day.</summary>
    public DateOnly? BriefingSentOn { get; private set; }

    /// <summary>Mornings only (05:00-11:30), so the 30-minute send window never crosses midnight.</summary>
    public void SetBriefingTime(TimeOnly? time)
    {
        if (time is { } t && (t < new TimeOnly(5, 0) || t > new TimeOnly(11, 30)))
        {
            throw new DomainException("briefing.time_invalid", "The morning summary time must be 05:00-11:30.");
        }

        BriefingTime = time is { } v ? new TimeOnly(v.Hour, v.Minute) : null;
    }

    /// <summary>"Bugün ekranım": the areas this member wants first on Today, in order. Empty means everything, as before.</summary>
    public List<string> FocusAreas { get; private set; } = [];

    /// <summary>When this member finished or skipped the setup wizard; null shows the one-time "set up Today" card.</summary>
    public DateTimeOffset? SetupCompletedAt { get; private set; }

    /// <summary>Saves the chosen areas (unknown ones are rejected, duplicates dropped, order kept) and marks setup done.</summary>
    public void SetFocus(IEnumerable<string> areas, DateTimeOffset now)
    {
        var list = areas.Select(a => a.Trim()).Where(a => a.Length > 0).Distinct().ToList();
        if (list.FirstOrDefault(a => !FocusArea.All.Contains(a)) is { } unknown)
        {
            throw new DomainException("focus.unknown_area", $"Unknown focus area '{unknown}'.");
        }

        FocusAreas = list;
        SetupCompletedAt ??= now;
    }

    /// <summary>"Akıllı ipuçları" on Today; off hides every tip for this member.</summary>
    public bool TipsEnabled { get; private set; } = true;

    public void SetTipsEnabled(bool enabled) => TipsEnabled = enabled;

    /// <summary>The evening (Sunday) or morning (Monday) the weekly family report comes.</summary>
    public static readonly IReadOnlySet<DayOfWeek> WeeklyReportDays = new HashSet<DayOfWeek> { DayOfWeek.Sunday, DayOfWeek.Monday };

    /// <summary>"Haftalık rapor": family-local time of the weekly report notification; null is off. Parents only.</summary>
    public TimeOnly? WeeklyReportTime { get; private set; } = new(19, 0);

    /// <summary>Sunday (this week, in the evening) or Monday (last week, in the morning).</summary>
    public DayOfWeek WeeklyReportDay { get; private set; } = DayOfWeek.Sunday;

    /// <summary>The family-local day the weekly report was last sent, so it goes once.</summary>
    public DateOnly? WeeklyReportSentOn { get; private set; }

    public void SetWeeklyReport(DayOfWeek day, TimeOnly? time)
    {
        if (!WeeklyReportDays.Contains(day))
        {
            throw new DomainException("weekly_report.day_invalid", "The weekly report comes on Sunday or Monday.");
        }

        if (time is { } t && t > new TimeOnly(23, 0))
        {
            throw new DomainException("weekly_report.time_invalid", "The weekly report time must be before 23:00.");
        }

        WeeklyReportDay = day;
        WeeklyReportTime = time is { } v ? new TimeOnly(v.Hour, v.Minute) : null;
    }

    /// <summary>True when the weekly report is due at <paramref name="local"/> and was not sent that day; marks it sent.</summary>
    public bool TakeWeeklyReport(DateTime local)
    {
        if (!IsParent || WeeklyReportTime is not { } at || local.DayOfWeek != WeeklyReportDay)
        {
            return false;
        }

        var day = DateOnly.FromDateTime(local);
        var time = TimeOnly.FromDateTime(local);
        if (WeeklyReportSentOn == day || time < at || time >= at.AddMinutes(30) || at.AddMinutes(30) < at)
        {
            return false;
        }

        WeeklyReportSentOn = day;
        return true;
    }

    /// <summary>True when the summary is due at <paramref name="local"/> and was not sent today; marks it sent.</summary>
    public bool TakeBriefing(DateTime local)
    {
        if (BriefingTime is not { } at)
        {
            return false;
        }

        var day = DateOnly.FromDateTime(local);
        var time = TimeOnly.FromDateTime(local);
        // A 30-minute window, so a late job run still sends it but a time set for later today doesn't fire at once.
        if (BriefingSentOn == day || time < at || time >= at.AddMinutes(30))
        {
            return false;
        }

        BriefingSentOn = day;
        return true;
    }
}

/// <summary>What a caregiver can reach: until when, which children (empty = all), and whether the health card.</summary>
/// <param name="Kinship">Set for a relative, null for a hired caregiver.</param>
/// <param name="CanPropose">May suggest adding or changing records (each waits for a parent).</param>
/// <param name="CanProposeDelete">May suggest deleting records.</param>
public record CaregiverAccess(DateTimeOffset? Until, IReadOnlyList<Guid> ChildIds, bool CanSeeHealth, Kinship? Kinship = null,
    bool CanPropose = true, bool CanProposeDelete = false)
{
    public static readonly CaregiverAccess Default = new(null, [], false);

    public void Validate(Family family, DateTimeOffset now)
    {
        if (Until is { } until && until <= now)
        {
            throw new DomainException("caregiver.until_invalid", "Access must end in the future.");
        }

        if (Kinship is { } k && !Enum.IsDefined(k))
        {
            throw new DomainException("caregiver.kinship_invalid", "Unknown kinship.");
        }

        if (ChildIds.Any(id => family.Children.All(c => c.Id != id)))
        {
            throw new DomainException("child.not_found", "Child not found.");
        }
    }
}

public enum HealthConsentMode
{
    /// <summary>A parent, for their child.</summary>
    Parent,

    /// <summary>The relative on their own Easy mode phone.</summary>
    ElderSelf,

    /// <summary>A parent stated the relative agreed (no phone, or agreed in writing).</summary>
    ElderAttested,
}

/// <summary>A child profile. Only a first name is kept (no surname) to minimise PII.</summary>
public class Child : Entity
{
    private Child() { }

    internal Child(Guid familyId, string firstName, int? birthYear, string color, CareKind kind = CareKind.Child,
        ElderRelation? relation = null, DateTimeOffset? consentAt = null)
    {
        FamilyId = familyId;
        Kind = kind;
        Relation = kind == CareKind.Elder ? relation ?? ElderRelation.Other : null;
        ConsentAt = consentAt;
        Update(firstName, birthYear, color);
    }

    /// <summary>A child, or an elderly relative the family looks after ("Yakınım"). Child-only features (screen time,
    /// school, cherries, allowance, feeding, child mode) never apply to an elder.</summary>
    public CareKind Kind { get; private set; }

    public bool IsElder => Kind == CareKind.Elder;

    /// <summary>Elders: how the person who added them is related ("Annem"). Null for children.</summary>
    public ElderRelation? Relation { get; private set; }

    /// <summary>Elders: the family member <see cref="Relation"/> is about. Only they see "Annem"; everyone else sees the
    /// first name. Null for profiles added before this was kept.</summary>
    public Guid? RelationOf { get; internal set; }

    /// <summary>When explicit consent for keeping this person's health data (medicines, readings, health card) was
    /// given: by a parent for a child, by the relative on their Easy mode phone, or a parent's statement that the relative
    /// agreed. Null = none (a child's health records cannot be added until a parent consents).</summary>
    public DateTimeOffset? ConsentAt { get; private set; }

    /// <summary>How <see cref="ConsentAt"/> was given; null for relatives added before this was kept (a parent's statement).</summary>
    public HealthConsentMode? ConsentMode { get; internal set; }

    /// <summary>The parent who consented or made the statement; null when the relative answered themselves.</summary>
    public Guid? ConsentByUserId { get; internal set; }

    /// <summary>Relatives: asked on their own Easy mode phone and not answered yet. Health records can be added meanwhile.</summary>
    public bool ConsentPending { get; internal set; }

    /// <summary>Relatives: said "Hayır" on their phone. No new health records; the existing ones are deleted
    /// <see cref="ConsentDeclineGraceDays"/> days later unless they agree in the meantime.</summary>
    public DateTimeOffset? ConsentDeclinedAt { get; private set; }

    public const int ConsentDeclineGraceDays = 7;

    /// <summary>Health records may be added or changed for this person.</summary>
    public bool HealthWritable => ConsentDeclinedAt is null && (ConsentAt is not null || (IsElder && ConsentPending));

    public void GiveHealthConsent(HealthConsentMode mode, Guid? byUserId, DateTimeOffset now)
    {
        if (mode == HealthConsentMode.Parent && IsElder)
        {
            mode = HealthConsentMode.ElderAttested;
        }

        if (mode != HealthConsentMode.Parent && !IsElder)
        {
            throw new DomainException("health.consent_invalid", "A child's consent is given by a parent.");
        }

        ConsentAt = now;
        ConsentMode = mode;
        ConsentByUserId = mode == HealthConsentMode.ElderSelf ? null : byUserId;
        ConsentPending = false;
        ConsentDeclinedAt = null;
    }

    /// <summary>The relative said "Hayır" on their own phone.</summary>
    public void DeclineHealthConsent(DateTimeOffset now)
    {
        ConsentAt = null;
        ConsentMode = null;
        ConsentByUserId = null;
        ConsentPending = false;
        ConsentDeclinedAt = now;
    }

    /// <summary>A parent withdrew consent: the caller deletes the health records.</summary>
    public void WithdrawHealthConsent()
    {
        ConsentAt = null;
        ConsentMode = null;
        ConsentByUserId = null;
        ConsentPending = false;
        ConsentDeclinedAt = null;
    }

    /// <summary>"Günlük kontrol": the relative says "İyiyim" by this family-local time each day; null for off.</summary>
    public TimeOnly? CheckInBy { get; private set; }

    /// <summary>The family-local day the relative's phone was last reminded to check in (once a day).</summary>
    public DateOnly? CheckInRemindedOn { get; private set; }

    public void SetCheckInBy(TimeOnly? time)
    {
        if (!IsElder)
        {
            throw new DomainException("child.not_elder", "Only a relative has a daily check-in.");
        }

        CheckInBy = time is { } t ? new TimeOnly(t.Hour, t.Minute) : null;
    }

    public void CheckInReminded(DateOnly day) => CheckInRemindedOn = day;

    /// <summary>"Ara ver": the profile is kept (records, documents, messages) but hidden from the profile switcher, Today and
    /// the calendar; reminders, the daily check-in, care visits and the relative's "Yardım" stop until <see cref="Resume"/>.</summary>
    public DateTimeOffset? PausedAt { get; private set; }

    public bool Paused => PausedAt is not null;

    public void Pause(DateTimeOffset now) => PausedAt ??= now;

    public void Resume() => PausedAt = null;

    /// <summary>A changed relation is now about <paramref name="by"/>, the member who changed it; the same one keeps its owner.</summary>
    public void SetRelation(ElderRelation relation, Guid? by = null)
    {
        if (Kind != CareKind.Elder)
        {
            throw new DomainException("child.not_elder", "Only a relative has a relation.");
        }

        if (Relation != relation)
        {
            Relation = relation;
            RelationOf = by;
        }
    }

    /// <summary>Elders were born long ago; children within the last 25 years.</summary>
    public int MinBirthYear => Kind == CareKind.Elder ? 1900 : DateTime.UtcNow.Year - 25;

    public Guid FamilyId { get; private set; }
    public string FirstName { get; private set; } = default!;
    public int? BirthYear { get; private set; }

    /// <summary>The day a baby added by "Bebek doğdu" was born; null for everyone else (only the year is asked).</summary>
    public DateOnly? BornOn { get; private set; }

    public void SetBornOn(DateOnly bornOn)
    {
        BornOn = bornOn;
        BirthYear = bornOn.Year;
    }

    /// <summary>A key from <see cref="ChildColors.All"/>; the app maps it to a colour.</summary>
    public string Color { get; private set; } = ChildColors.All[0];

    /// <summary>Daily screen time goal in minutes (family-local day), or null for no goal.</summary>
    public int? DailyScreenMinutes { get; private set; }

    /// <summary>Child mode site filter: harmful sites (adult, gambling, malware) blocked and safe search on. On by default.</summary>
    public bool WebFilterSafe { get; private set; } = true;

    /// <summary>Child mode site filter: only the sites the parents allowed open.</summary>
    public bool WebAllowListOnly { get; private set; }

    public void SetWebFilter(bool safe, bool allowListOnly)
    {
        WebFilterSafe = safe;
        WebAllowListOnly = allowListOnly;
    }

    /// <summary>Storage key of the encrypted profile photo, or null when the child has none.</summary>
    public string? PhotoKey { get; private set; }
    public string? PhotoContentType { get; private set; }

    /// <summary>When the photo last changed; part of the photo URL so apps fetch a new one after a change.</summary>
    public DateTimeOffset? PhotoUpdatedAt { get; private set; }

    /// <summary>Sets the profile photo and returns the key of the one it replaces (to delete), if any. A new photo replaces a drawn
    /// look too, which would otherwise be shown in its place.</summary>
    public string? SetPhoto(string key, string contentType, DateTimeOffset now)
    {
        var old = PhotoKey;
        PhotoKey = key;
        PhotoContentType = contentType;
        PhotoUpdatedAt = now;
        Look = null;
        return old;
    }

    /// <summary>Removes the profile photo and returns its key (to delete), if there was one.</summary>
    public string? RemovePhoto()
    {
        var old = PhotoKey;
        PhotoKey = null;
        PhotoContentType = null;
        PhotoUpdatedAt = null;
        return old;
    }

    /// <summary>The drawn avatar chosen in "Profil görünümü" (<see cref="AvatarLook"/>, e.g. "woman:powder"), or null for the
    /// default drawing. A photo, when there is one, is shown instead.</summary>
    public string? Look { get; private set; }

    /// <summary>Sets or clears (null) the drawn avatar; throws on an unknown drawing or background.</summary>
    public void SetLook(string? look) => Look = AvatarLook.Normalize(look);

    public const int MinScreenGoal = 5;
    public const int MaxScreenGoal = 24 * 60;

    /// <summary>Daily homework + reading minimum in minutes, or null for no goal.</summary>
    public int? DailyStudyMinutes { get; private set; }

    public const int MinStudyGoal = 5;
    public const int MaxStudyGoal = 4 * 60;

    public void SetStudyGoal(int? minutes)
    {
        if (minutes is { } m && (m < MinStudyGoal || m > MaxStudyGoal))
        {
            throw new DomainException("child.study_goal_invalid", $"Daily goal must be {MinStudyGoal}-{MaxStudyGoal} minutes.");
        }

        DailyStudyMinutes = minutes;
    }

    /// <summary>"Sınavlar bitince geri al": the goal to go back to (null = no goal) once <see cref="ScreenGoalRestoreOn"/> comes.</summary>
    public int? ScreenGoalRestoreMinutes { get; private set; }

    /// <summary>The family-local day a lowered goal goes back; null when nothing is pending.</summary>
    public DateOnly? ScreenGoalRestoreOn { get; private set; }

    /// <summary>Lowers the daily goal for a while (an exam week); the current goal comes back on <paramref name="restoreOn"/>.</summary>
    public void LowerScreenTimeGoalUntil(int minutes, DateOnly? restoreOn)
    {
        var previous = ScreenGoalRestoreOn is null ? DailyScreenMinutes : ScreenGoalRestoreMinutes;
        SetScreenTimeGoal(minutes);
        if (restoreOn is { } day)
        {
            ScreenGoalRestoreMinutes = previous;
            ScreenGoalRestoreOn = day;
        }
    }

    /// <summary>Puts the earlier goal back when its day has come; true when something changed.</summary>
    public bool RestoreScreenTimeGoal(DateOnly today)
    {
        if (ScreenGoalRestoreOn is not { } day || today < day)
        {
            return false;
        }

        DailyScreenMinutes = ScreenGoalRestoreMinutes;
        ScreenGoalRestoreMinutes = null;
        ScreenGoalRestoreOn = null;
        return true;
    }

    public void SetScreenTimeGoal(int? minutes)
    {
        if (minutes is { } m && (m < MinScreenGoal || m > MaxScreenGoal))
        {
            throw new DomainException("child.screen_goal_invalid", $"Daily goal must be {MinScreenGoal}-{MaxScreenGoal} minutes.");
        }

        DailyScreenMinutes = minutes;
        ScreenGoalRestoreMinutes = null;
        ScreenGoalRestoreOn = null;
    }

    public void Update(string firstName, int? birthYear, string color)
    {
        if (string.IsNullOrWhiteSpace(firstName) || firstName.Trim().Length > 40)
        {
            throw new DomainException("child.name_invalid", "Child first name must be 1-40 characters.");
        }

        if (birthYear is { } y && (y < MinBirthYear || y > DateTime.UtcNow.Year))
        {
            throw new DomainException("child.birth_year_invalid", "Birth year is out of range.");
        }

        if (!ChildColors.IsValid(color))
        {
            throw new DomainException("child.color_invalid", $"Color must be one of: {string.Join(", ", ChildColors.All)}.");
        }

        FirstName = firstName.Trim();
        BirthYear = birthYear;
        Color = color;
    }
}

public enum CareKind
{
    Child = 0,
    Elder = 1,
}

/// <summary>How a "Yakınım" profile is related to the family member who added them. The app shows it as the name
/// ("Annem"); "Aile büyüğü" is never used.</summary>
public enum ElderRelation
{
    Mother = 1,
    Father = 2,
    MaternalGrandmother = 3,
    PaternalGrandmother = 4,
    Grandfather = 5,
    MotherInLaw = 6,
    FatherInLaw = 7,
    Other = 8,
}

/// <summary>Colour keys for children. Red and orange are left out on purpose: red is the brand colour and
/// orange marks delays, so neither may be mistaken for a child.</summary>
public static class ChildColors
{
    public static readonly IReadOnlyList<string> All = ["sky", "mint", "lavender", "sun", "teal", "indigo"];

    public static bool IsValid(string? color) => color is not null && All.Contains(color);
}

/// <summary>The setup wizard's areas; each one groups existing features ("Okul, sınav, ödev" = study, school run…).</summary>
public static class FocusArea
{
    public const string School = "school";
    public const string Tasks = "tasks";
    public const string ScreenTime = "screen";
    public const string Baby = "baby";
    public const string Health = "health";
    public const string Cherries = "cherries";
    public const string Routines = "routines";
    public const string Shopping = "shopping";
    public const string Teamwork = "teamwork";

    /// <summary>Yakınım: daily "İyiyim" check-in and the Help call.</summary>
    public const string ElderDaily = "elderDaily";

    /// <summary>Yakınım: medicines and measurements (blood pressure, sugar…).</summary>
    public const string ElderHealth = "elderHealth";

    /// <summary>Yakınım: who calls and visits when.</summary>
    public const string ElderVisits = "elderVisits";

    public static readonly IReadOnlySet<string> All = new HashSet<string>
    {
        School, Tasks, ScreenTime, Baby, Health, Cherries, Routines, Shopping, Teamwork, ElderDaily, ElderHealth, ElderVisits,
    };
}

/// <summary>A drawn avatar: one of Hally's drawings on one of the palette's pastel backgrounds, written "drawing:background".</summary>
public static class AvatarLook
{
    public static readonly IReadOnlySet<string> Drawings =
        new HashSet<string> { "woman", "womanBob", "man", "manShort", "girl", "boy", "grandma", "grandpa" };

    public static readonly IReadOnlySet<string> Backgrounds =
        new HashSet<string> { "powder", "peach", "butter", "sage", "mist", "lavender" };

    public const int MaxLength = 24;

    /// <summary>Null or blank clears it; otherwise returns the trimmed value or throws <see cref="DomainException"/>.</summary>
    public static string? Normalize(string? look)
    {
        if (string.IsNullOrWhiteSpace(look))
        {
            return null;
        }

        var parts = look.Trim().Split(':');
        if (parts.Length != 2 || !Drawings.Contains(parts[0]) || !Backgrounds.Contains(parts[1]))
        {
            throw new DomainException("avatar.look_invalid", "Unknown avatar drawing or background.");
        }

        return $"{parts[0]}:{parts[1]}";
    }
}
