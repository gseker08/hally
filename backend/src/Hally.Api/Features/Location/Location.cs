using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Consents;
using Hally.Api.Features.Messages;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Location;
using Hally.Domain.Notifications;
using Hally.Domain.Privacy;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Location;

/// <summary>One pin on the family map. Position fields are null when the person doesn't share (or no fix arrived yet).</summary>
/// <param name="Kind">Member or Child.</param>
/// <param name="Role">Members only: Owner, Adult, Caregiver or another non-parent role.</param>
/// <param name="Kinship">Family members ("Aile üyesi") only: how they are related (PaternalGrandmother…); null for hired caregivers.</param>
/// <param name="VisibleTo">Non-parent members who may see this person; only sent to parents and to the person themselves.</param>
/// <param name="Consent">Relatives ("Yakınım") the family asked to see: pending, yes or no, as they answered on their Kolay mod phone.</param>
/// <param name="Elder">A relative ("Yakınım"), not a child.</param>
public record LocationPersonDto(
    Guid Id,
    string Kind,
    string Name,
    string? Role,
    string? Kinship,
    bool Me,
    bool Sharing,
    DateTimeOffset? Until,
    double? Latitude,
    double? Longitude,
    double? AccuracyMeters,
    int? BatteryPercent,
    DateTimeOffset? PositionAt,
    Guid? PlaceId,
    DateTimeOffset? PlaceSince,
    IReadOnlyList<Guid>? VisibleTo,
    string? Consent = null,
    bool Elder = false);

public record PlaceDto(Guid Id, string Name, string Emoji, double Latitude, double Longitude, int RadiusMeters, IReadOnlyList<Guid> WatchIds, bool NotifyArrive, bool NotifyLeave);

public record FamilyLocationsDto(IReadOnlyList<LocationPersonDto> People, IReadOnlyList<PlaceDto> Places);

/// <param name="Duration">Hour, Today or Always.</param>
/// <param name="VisibleTo">Caregivers / family members (user ids) who may see me. Parents always do.</param>
public record ShareRequest(bool Enabled, ShareDuration? Duration, IReadOnlyList<Guid>? VisibleTo);

public record ChildShareRequest(bool Enabled, IReadOnlyList<Guid>? VisibleTo);

/// <param name="At">When the phone took the fix (defaults to now; future times are clamped).</param>
public record PositionRequest(double Latitude, double Longitude, double? AccuracyMeters, int? BatteryPercent, DateTimeOffset? At);

public record PositionResultDto(bool Sharing);

public record PlaceRequest(string Name, string? Emoji, double Latitude, double Longitude, int RadiusMeters, IReadOnlyList<Guid>? WatchIds, bool NotifyArrive, bool NotifyLeave);

/// <summary>What the child's phone shows: the always-visible "Konumun ailenle paylaşılıyor" notice and the places.</summary>
public record ChildPlaceDto(Guid Id, string Name, string Emoji, bool Here, bool Alerts);

/// <param name="Ask">Kolay mod: the family asked to see this relative on the map and they have not answered yet.</param>
/// <param name="CanStop">Kolay mod: the relative shares because they said yes, so they can turn it off themselves.</param>
/// <param name="CanStart">Kolay mod: not sharing and not asked; the relative can start sharing themselves.</param>
public record ChildLocationDto(bool Sharing, IReadOnlyList<ChildPlaceDto> Places, bool Ask = false, bool CanStop = false, bool CanStart = false);

/// <summary>A relative's own answer on their Kolay mod phone.</summary>
public record LocationConsentRequest(bool Share);

public record LocationEvent(Guid FamilyId);

public class LocationService(HallyDbContext db, NotificationPublisher publisher, IHubContext<ChatHub, IChatClient> hub, TimeProvider clock, ILogger<LocationService> logger)
{
    /// <summary>The map as <paramref name="viewer"/> may see it. Parents see everyone; a caregiver or family member sees
    /// themselves plus the people who let them (children only within their child list).</summary>
    public async Task<FamilyLocationsDto> MapAsync(Guid familyId, Guid viewer, FamilyAccessInfo access, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var shares = await db.LocationShares.AsNoTracking().Where(s => s.FamilyId == familyId).ToListAsync(ct);
        var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).OrderBy(m => m.CreatedAt)
            .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { m.UserId, m.Role, m.Kinship, u.DisplayName }).ToListAsync(ct);
        var children = await db.Children.AsNoTracking().Where(c => c.FamilyId == familyId).OrderBy(c => c.CreatedAt).Select(c => new { c.Id, c.FirstName, c.Kind }).ToListAsync(ct);

        var people = new List<LocationPersonDto>();
        foreach (var m in members)
        {
            var share = shares.FirstOrDefault(s => s.Kind == LocationSubject.Member && s.SubjectId == m.UserId);
            var me = m.UserId == viewer;
            if (!access.IsParent && !me && share?.SeenBy(viewer) != true)
            {
                continue;
            }

            people.Add(ToDto(m.UserId, LocationSubject.Member, m.DisplayName, m.Role.ToString(), m.Kinship?.ToString(), me, share, access.IsParent || me, now));
        }

        foreach (var c in children)
        {
            var share = shares.FirstOrDefault(s => s.Kind == LocationSubject.Child && s.SubjectId == c.Id);
            if (!access.IsParent && (!access.SeesChild(c.Id) || share?.SeenBy(viewer) != true))
            {
                continue;
            }

            var dto = ToDto(c.Id, LocationSubject.Child, c.FirstName, null, null, false, share, access.IsParent, now);
            people.Add(c.Kind == CareKind.Elder ? dto with { Elder = true, Consent = ConsentState(share) } : dto);
        }

        var places = await db.Places.AsNoTracking().Where(p => p.FamilyId == familyId).OrderBy(p => p.CreatedAt).ToListAsync(ct);
        // Who a place alerts about, and when, is the parents' setting; others only need the place on their map.
        return new FamilyLocationsDto(people, places.Select(ToDto)
            .Select(p => access.IsParent ? p : p with { WatchIds = [], NotifyArrive = false, NotifyLeave = false }).ToList());
    }

    private static LocationPersonDto ToDto(Guid id, LocationSubject kind, string name, string? role, string? kinship, bool me, LocationShare? share, bool showAudience, DateTimeOffset now)
    {
        var active = share?.IsActive(now) == true;
        var pos = active && share!.HasPosition;
        return new LocationPersonDto(id, kind.ToString(), name, role, kinship, me, active, active ? share!.Until : null,
            pos ? share!.Latitude : null, pos ? share!.Longitude : null, pos ? share!.AccuracyMeters : null, pos ? share!.BatteryPercent : null,
            pos ? share!.PositionAt : null, pos ? share!.PlaceId : null, pos ? share!.PlaceSince : null,
            showAudience ? share?.VisibleTo ?? [] : null);
    }

    /// <summary>A relative's answer while the family wants to see them: pending, yes or no; null when sharing is off.</summary>
    private static string? ConsentState(LocationShare? share) =>
        share is { Enabled: true, NeedsConsent: true } ? share.Consent switch { true => "yes", false => "no", null => "pending" } : null;

    public static PlaceDto ToDto(Place p) => new(p.Id, p.Name, p.Emoji, p.Latitude, p.Longitude, p.RadiusMeters, p.WatchIds, p.NotifyArrive, p.NotifyLeave);

    /// <summary>"Konumum": the caller turns their own sharing on (for an hour, for today, or always) or off.</summary>
    public async Task SetMineAsync(Guid familyId, Guid userId, ShareRequest request, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var share = await ShareAsync(familyId, LocationSubject.Member, userId, now, ct);
        DateTimeOffset? until = null;
        if (request.Enabled)
        {
            switch (request.Duration ?? ShareDuration.Always)
            {
                case ShareDuration.Hour:
                    until = now.AddHours(1);
                    break;
                case ShareDuration.Today:
                    var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
                    until = FamilyTimeZone.StartOfDay(FamilyTimeZone.LocalDate(now, tz).AddDays(1), tz);
                    break;
            }
        }

        share.Set(request.Enabled, until, await AudienceAsync(familyId, request.VisibleTo, userId, ct), now);
        await db.SaveChangesAsync(ct);
        await AnnounceAsync(familyId, ct);
    }

    /// <summary>A parent turns a child's sharing on or off. The child sees it on their phone and cannot turn it off.
    /// A relative ("Yakınım") is only asked: their Kolay mod phone shares after they say yes, and they can stop it.</summary>
    public async Task SetChildAsync(Guid familyId, Guid childId, ChildShareRequest request, CancellationToken ct)
    {
        var kind = await db.Children.Where(c => c.Id == childId && c.FamilyId == familyId).Select(c => (CareKind?)c.Kind).FirstOrDefaultAsync(ct)
                   ?? throw new NotFoundException("child.not_found", "Child not found.");

        var now = clock.GetUtcNow();
        var share = await ShareAsync(familyId, LocationSubject.Child, childId, now, ct);
        var wasOn = share.Enabled;
        share.Set(request.Enabled, null, await AudienceAsync(familyId, request.VisibleTo, null, ct), now);
        if (kind == CareKind.Elder && request.Enabled && (!wasOn || !share.NeedsConsent))
        {
            share.AskConsent();
        }

        await db.SaveChangesAsync(ct);
        await AnnounceAsync(familyId, ct);
    }

    /// <summary>A phone reports where it is. Ignored (Sharing=false) when its owner doesn't share right now.</summary>
    public async Task<bool> ReportAsync(Guid familyId, LocationSubject kind, Guid subjectId, PositionRequest request, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var share = await db.LocationShares.FirstOrDefaultAsync(s => s.FamilyId == familyId && s.Kind == kind && s.SubjectId == subjectId, ct);
        if (share is null || !share.IsActive(now))
        {
            return false;
        }

        var at = request.At is { } t && t < now ? t : now;
        var places = await db.Places.AsNoTracking().Where(p => p.FamilyId == familyId).ToListAsync(ct);
        var changes = share.Report(request.Latitude, request.Longitude, request.AccuracyMeters, request.BatteryPercent, at, places);
        var visits = changes.Select(c => (Visit: new PlaceVisit(familyId, c.Place.Id, kind, subjectId, c.Kind, at), c.Place)).ToList();
        db.PlaceVisits.AddRange(visits.Select(v => v.Visit));
        await db.SaveChangesAsync(ct);
        foreach (var (visit, place) in visits.Where(v => v.Place.Alerts(subjectId, v.Visit.Transition)))
        {
            await AlertAsync(share, place, visit, ct);
        }

        await AnnounceAsync(familyId, ct);
        return true;
    }

    public async Task<ChildLocationDto> ChildViewAsync(Guid familyId, Guid childId, CancellationToken ct)
    {
        var share = await db.LocationShares.AsNoTracking().FirstOrDefaultAsync(s => s.FamilyId == familyId && s.Kind == LocationSubject.Child && s.SubjectId == childId, ct);
        var sharing = share?.IsActive(clock.GetUtcNow()) == true;
        var ask = share is { Enabled: true, NeedsConsent: true, Consent: null };
        var elder = await IsElderAsync(familyId, childId, ct);
        var places = await db.Places.AsNoTracking().Where(p => p.FamilyId == familyId).OrderBy(p => p.CreatedAt).ToListAsync(ct);
        return new ChildLocationDto(sharing, sharing
            ? places.Select(p => new ChildPlaceDto(p.Id, p.Name, p.Emoji, share!.PlaceId == p.Id, p.WatchIds.Contains(childId) && (p.NotifyArrive || p.NotifyLeave))).ToList()
            : [],
            Ask: ask,
            CanStop: sharing && share!.NeedsConsent,
            CanStart: elder && !sharing && !ask);
    }

    private Task<bool> IsElderAsync(Guid familyId, Guid childId, CancellationToken ct) =>
        db.Children.AsNoTracking().AnyAsync(c => c.Id == childId && c.FamilyId == familyId && c.Kind == CareKind.Elder, ct);

    /// <summary>The relative answers on their Kolay mod phone: yes starts sharing (also unasked), no (now or later) stops it.</summary>
    public async Task<ChildLocationDto> AnswerAsync(Guid familyId, Guid childId, bool share, CancellationToken ct)
    {
        if (!await IsElderAsync(familyId, childId, ct))
        {
            throw new ForbiddenException("elder.only", "Only a relative's Kolay mod phone decides on its own location.");
        }

        var now = clock.GetUtcNow();
        var s = await ShareAsync(familyId, LocationSubject.Child, childId, now, ct);
        var before = s.Consent;
        s.Answer(share, now);
        if (before != share)
        {
            db.ConsentRecords.Add(new ConsentRecord(ConsentKind.Location, share ? ConsentAction.Given : ConsentAction.Withdrawn, null, familyId, childId,
                "self", ConsentTexts.Current, now));
        }

        if (before != share)
        {
            await NotifyAnswerAsync(familyId, childId, share, now, ct);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);

        await AnnounceAsync(familyId, ct);
        return await ChildViewAsync(familyId, childId, ct);
    }

    /// <summary>Tells the parents (and whoever may see the relative) that they said yes, or stopped sharing.</summary>
    private async Task NotifyAnswerAsync(Guid familyId, Guid childId, bool share, DateTimeOffset now, CancellationToken ct)
    {
        try
        {
            var name = await db.Children.AsNoTracking().Where(c => c.Id == childId).Select(c => c.FirstName).FirstAsync(ct);
            var parents = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct);
            var key = share ? "location.consent.given" : "location.consent.stopped";
            foreach (var p in parents)
            {
                var lang = Locales.Normalize(p.Locale);
                await publisher.AddAsync(p.Id, familyId, share ? NotificationKind.ConsentGiven : NotificationKind.ConsentDeclined,
                    Texts.Get(lang, key + ".title", ("name", name)), Texts.Get(lang, key + ".body", ("name", name)),
                    null, childId, $"location-consent:{childId:N}:{p.Id:N}:{now.ToUnixTimeSeconds()}", ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Location consent notification failed");
        }
    }

    public async Task<PlaceDto> SavePlaceAsync(Guid familyId, Guid? placeId, Guid userId, PlaceRequest request, CancellationToken ct)
    {
        Place place;
        if (placeId is { } id)
        {
            place = await db.Places.FirstOrDefaultAsync(p => p.Id == id && p.FamilyId == familyId, ct)
                    ?? throw new NotFoundException("place.not_found", "Place not found.");
        }
        else
        {
            if (await db.Places.CountAsync(p => p.FamilyId == familyId, ct) >= Place.MaxPerFamily)
            {
                throw new DomainException("place.too_many", $"At most {Place.MaxPerFamily} places.");
            }

            place = new Place(familyId, userId, clock.GetUtcNow());
            db.Places.Add(place);
        }

        var known = await SubjectIdsAsync(familyId, ct);
        place.Update(request.Name ?? "", request.Emoji, request.Latitude, request.Longitude, request.RadiusMeters,
            (request.WatchIds ?? []).Where(known.Contains), request.NotifyArrive, request.NotifyLeave);
        await db.SaveChangesAsync(ct);
        await AnnounceAsync(familyId, ct);
        return ToDto(place);
    }

    public async Task DeletePlaceAsync(Guid familyId, Guid placeId, CancellationToken ct)
    {
        var place = await db.Places.FirstOrDefaultAsync(p => p.Id == placeId && p.FamilyId == familyId, ct)
                    ?? throw new NotFoundException("place.not_found", "Place not found.");
        await db.LocationShares.Where(s => s.PlaceId == placeId)
            .ExecuteUpdateAsync(s => s.SetProperty(x => x.PlaceId, (Guid?)null).SetProperty(x => x.PlaceSince, (DateTimeOffset?)null), ct);
        db.Places.Remove(place); // cascades to its visits
        await db.SaveChangesAsync(ct);
        await AnnounceAsync(familyId, ct);
    }

    /// <summary>Temporary shares that ran out are turned off and their position forgotten (every few minutes).</summary>
    public async Task<int> ExpireAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var expired = await db.LocationShares.Where(s => s.Enabled && s.Until != null && s.Until <= now).Take(500).ToListAsync(ct);
        foreach (var share in expired)
        {
            share.Expire(now);
        }

        await db.SaveChangesAsync(ct);
        foreach (var familyId in expired.Select(s => s.FamilyId).Distinct())
        {
            await AnnounceAsync(familyId, ct);
        }

        return expired.Count;
    }

    private async Task<LocationShare> ShareAsync(Guid familyId, LocationSubject kind, Guid subjectId, DateTimeOffset now, CancellationToken ct)
    {
        var share = await db.LocationShares.FirstOrDefaultAsync(s => s.FamilyId == familyId && s.Kind == kind && s.SubjectId == subjectId, ct);
        if (share is null)
        {
            share = new LocationShare(familyId, kind, subjectId, now);
            db.LocationShares.Add(share);
        }

        return share;
    }

    /// <summary>Only the family's non-parent members can be picked (parents always see); never yourself.</summary>
    private async Task<List<Guid>> AudienceAsync(Guid familyId, IReadOnlyList<Guid>? requested, Guid? self, CancellationToken ct)
    {
        if (requested is not { Count: > 0 })
        {
            return [];
        }

        var others = await db.FamilyMembers.AsNoTracking()
            .Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Owner && m.Role != FamilyRole.Adult)
            .Select(m => m.UserId).ToListAsync(ct);
        return requested.Where(id => others.Contains(id) && id != self).Distinct().ToList();
    }

    private async Task<HashSet<Guid>> SubjectIdsAsync(Guid familyId, CancellationToken ct)
    {
        var ids = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).Select(m => m.UserId).ToListAsync(ct);
        ids.AddRange(await db.Children.AsNoTracking().Where(c => c.FamilyId == familyId).Select(c => c.Id).ToListAsync(ct));
        return ids.ToHashSet();
    }

    /// <summary>"🏫 Okul: Deniz vardı · 08:12" to the parents, and to the caregivers/family members who may see that person.</summary>
    private async Task AlertAsync(LocationShare share, Place place, PlaceVisit visit, CancellationToken ct)
    {
        var (familyId, kind, subjectId, transition, at) = (visit.FamilyId, visit.Kind, visit.SubjectId, visit.Transition, visit.At);
        try
        {
            var name = kind == LocationSubject.Child
                ? await db.Children.AsNoTracking().Where(c => c.Id == subjectId).Select(c => c.FirstName).FirstAsync(ct)
                : await db.Users.AsNoTracking().Where(u => u.Id == subjectId).Select(u => u.DisplayName).FirstAsync(ct);
            name = name.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? name;
            var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
            var time = FamilyTimeZone.ToFamilyTime(at, tz).ToString("HH:mm");
            var now = clock.GetUtcNow();
            var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { m, u.Locale }).ToListAsync(ct);
            foreach (var r in members.Where(r => r.m.UserId != subjectId))
            {
                if (!r.m.IsParent && (!share.SeenBy(r.m.UserId) || !r.m.HasAccess(now)
                                      || (kind == LocationSubject.Child && r.m.ChildIds.Count > 0 && !r.m.ChildIds.Contains(subjectId))))
                {
                    continue;
                }

                var key = transition == PlaceTransition.Arrived ? "place.arrived" : "place.left";
                var title = Texts.Get(r.Locale, key, ("name", name), ("place", $"{place.Emoji} {place.Name}"));
                await publisher.AddAsync(r.m.UserId, familyId, transition == PlaceTransition.Arrived ? NotificationKind.PlaceArrived : NotificationKind.PlaceLeft,
                    title, time, null, place.Id, $"place:{visit.Id:N}:{r.m.UserId:N}", ct);
            }

            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Place alert failed");
        }
    }

    private async Task AnnounceAsync(Guid familyId, CancellationToken ct)
    {
        try
        {
            var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).Select(m => m.UserId).ToListAsync(ct);
            await hub.Clients.Groups(members.Select(ChatHub.UserGroup).ToList()).LocationChanged(new LocationEvent(familyId));
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Realtime location event failed");
        }
    }
}

/// <summary>The family map. Caregivers and family members may use it for themselves and see who let them; places and
/// children's sharing are for parents.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}")]
public class LocationController(LocationService location) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet("locations")]
    public Task<FamilyLocationsDto> Map(Guid familyId, CancellationToken ct) => location.MapAsync(familyId, User.UserId(), HttpContext.Access(), ct);

    [CaregiverAllowed]
    [HttpPut("locations/me")]
    public async Task<FamilyLocationsDto> SetMine(Guid familyId, ShareRequest request, CancellationToken ct)
    {
        await location.SetMineAsync(familyId, User.UserId(), request, ct);
        return await Map(familyId, ct);
    }

    [CaregiverAllowed]
    [HttpPost("locations/me/position")]
    public async Task<PositionResultDto> Report(Guid familyId, PositionRequest request, CancellationToken ct) =>
        new(await location.ReportAsync(familyId, LocationSubject.Member, User.UserId(), request, ct));

    [HttpPut("children/{childId:guid}/location")]
    public async Task<FamilyLocationsDto> SetChild(Guid familyId, Guid childId, ChildShareRequest request, CancellationToken ct)
    {
        await location.SetChildAsync(familyId, childId, request, ct);
        return await Map(familyId, ct);
    }

    [HttpPost("places")]
    public Task<PlaceDto> AddPlace(Guid familyId, PlaceRequest request, CancellationToken ct) => location.SavePlaceAsync(familyId, null, User.UserId(), request, ct);

    [HttpPut("places/{placeId:guid}")]
    public Task<PlaceDto> UpdatePlace(Guid familyId, Guid placeId, PlaceRequest request, CancellationToken ct) =>
        location.SavePlaceAsync(familyId, placeId, User.UserId(), request, ct);

    [HttpDelete("places/{placeId:guid}")]
    public async Task<IActionResult> DeletePlace(Guid familyId, Guid placeId, CancellationToken ct)
    {
        await location.DeletePlaceAsync(familyId, placeId, ct);
        return NoContent();
    }
}

/// <summary>The child's phone reports its position while a parent has sharing on, and always shows that it does.</summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.Policy)]
[Route("api/v1/child/location")]
public class ChildLocationController(LocationService location) : ControllerBase
{
    [HttpGet]
    public Task<ChildLocationDto> Get(CancellationToken ct) => location.ChildViewAsync(User.ChildFamilyId(), User.ChildId(), ct);

    [HttpPost]
    public async Task<ChildLocationDto> Report(PositionRequest request, CancellationToken ct)
    {
        await location.ReportAsync(User.ChildFamilyId(), LocationSubject.Child, User.ChildId(), request, ct);
        return await Get(ct);
    }

    /// <summary>Kolay mod: "Konumunuz ailenizle paylaşılsın mı?" answered, or "Paylaşmayı durdur".</summary>
    [HttpPost("consent")]
    public Task<ChildLocationDto> Consent(LocationConsentRequest request, CancellationToken ct) =>
        location.AnswerAsync(User.ChildFamilyId(), User.ChildId(), request.Share, ct);
}
