using System.Text.Json;
using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Messages;
using Hally.Api.Features.Notifications;
using Hally.Domain.Calls;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Calls;

/// <param name="Identity"><c>u:{userId}</c> for an adult, <c>c:{childId}</c> for a child's phone.</param>
/// <param name="Kind">Parent, Caregiver, Relative (a family member such as a grandparent) or Child.</param>
public record CallPartyDto(string Identity, string Name, string Kind, Guid? UserId, Guid? ChildId);

/// <param name="InCall">Identities in the room right now.</param>
public record CallDto(Guid Id, Guid FamilyId, string Kind, bool Video, string Status, CallPartyDto Caller, CallPartyDto? Callee,
    IReadOnlyList<string> Invited, IReadOnlyList<string> InCall, DateTimeOffset StartedAt, DateTimeOffset? AnsweredAt, DateTimeOffset? EndedAt,
    int? DurationSeconds);

/// <summary>What an app needs to enter the call's room on the LiveKit server.</summary>
public record CallJoinDto(CallDto Call, string Url, string Token, string Room, string Identity);

/// <param name="To">"family" for a family call, an adult's user id, or <c>child:{childId}</c>.</param>
public record StartCallRequest(string To, bool Video = true);

/// <param name="To">An adult's user id (the child's parents).</param>
public record ChildStartCallRequest(Guid To, bool Video = true);

/// <param name="Reason">Why this person cannot be called right now (e.g. <c>quiet_hours</c>); null when they can.</param>
public record CallContactDto(string To, CallPartyDto Party, string? Reason);

/// <param name="SiblingChat">Children's phones may write to each other; null (older apps) keeps the current setting.</param>
public record CallSettingsDto(bool CaregiverCanCallChildren, bool ChildQuietHours, bool? SiblingChat = null);

public record ChildPushTokenRequest(string? Token, string? VoipToken = null);

/// <summary>Sent on the live channel to every adult in the call when it starts, someone joins or leaves, or it ends.</summary>
public record CallEvent(Guid FamilyId, CallDto Call);

public class StartCallRequestValidator : AbstractValidator<StartCallRequest>
{
    public StartCallRequestValidator() => RuleFor(x => x.To).NotEmpty().MaximumLength(60);
}

public class ChildPushTokenRequestValidator : AbstractValidator<ChildPushTokenRequest>
{
    public ChildPushTokenRequestValidator()
    {
        RuleFor(x => x.Token).MaximumLength(4096);
        RuleFor(x => x.VoipToken).MaximumLength(200);
    }
}

/// <summary>
/// Voice and video calls inside a family (see docs/calls.md). Who may call whom:
/// parents call everyone; a caregiver calls the parents, and the children's phones only if the parents allow it;
/// a child's phone (child mode) calls and is called by its parents. Children's phones do not ring in quiet hours.
/// Only parents start a family call; it rings the other parents and the children's phones.
/// </summary>
public class CallService(HallyDbContext db, LiveKitTokens tokens, IPushSender push, IVoipPushSender voip, IHubContext<ChatHub, IChatClient> hub,
    TimeProvider clock, ILogger<CallService> logger)
{
    public const string FamilyTarget = "family";
    public const string ChildPrefix = "child:";

    /// <summary>The caller: an adult with their role and child scope, or a child's phone.</summary>
    public record Party(Guid FamilyId, string Identity, Guid? UserId, Guid? ChildId, FamilyRole? Role, IReadOnlySet<Guid>? ChildScope)
    {
        public bool IsChild => ChildId is not null;
        public bool IsParent => Role is FamilyRole.Owner or FamilyRole.Adult;

        public static Party Adult(Guid familyId, Guid userId, FamilyAccessInfo access) =>
            new(familyId, CallIdentity.Adult(userId), userId, null, access.Role, access.ChildScope);

        public static Party Child(Guid familyId, Guid childId) => new(familyId, CallIdentity.Child(childId), null, childId, null, null);
    }

    /// <param name="Relative">A family member (a caregiver with a kinship, e.g. a grandparent).</param>
    /// <param name="ChildScope">A caregiver's or family member's children (null = all).</param>
    private sealed record Person(string Identity, string Name, string Kind, Guid? UserId, Guid? ChildId, FamilyRole? Role, bool Reachable,
        bool Relative = false, IReadOnlySet<Guid>? ChildScope = null)
    {
        public bool IsParent => Role is FamilyRole.Owner or FamilyRole.Adult;

        public bool Sees(Guid childId) => ChildScope is null || ChildScope.Contains(childId);

        public CallPartyDto Dto => new(Identity, Name, Kind, UserId, ChildId);
    }

    private sealed record Roster(Family Family, Dictionary<string, Person> People);

    public async Task<IReadOnlyList<CallContactDto>> ContactsAsync(Party me, CancellationToken ct)
    {
        var roster = await RosterAsync(me.FamilyId, ct);
        var now = clock.GetUtcNow();
        var list = new List<CallContactDto>();
        if (me.IsParent)
        {
            list.Add(new CallContactDto(FamilyTarget, new CallPartyDto(FamilyTarget, roster.Family.Name, "Family", null, null), null));
        }

        foreach (var p in roster.People.Values.Where(p => p.Identity != me.Identity && CanCall(roster, me, p)))
        {
            var reason = p.ChildId is not null && roster.Family.InChildQuietHours(now) ? "quiet_hours" : null;
            list.Add(new CallContactDto(p.ChildId is { } c ? $"{ChildPrefix}{c}" : p.UserId!.Value.ToString(), p.Dto, reason));
        }

        return list;
    }

    public async Task<CallJoinDto> StartAsync(Party me, string to, bool video, CancellationToken ct)
    {
        if (!tokens.Options.Configured)
        {
            throw new CallsUnavailableException();
        }

        var roster = await RosterAsync(me.FamilyId, ct);
        var now = clock.GetUtcNow();
        Call call;
        if (to == FamilyTarget)
        {
            if (!me.IsParent)
            {
                throw new DomainException("call.not_allowed", "Only parents start a family call.");
            }

            var quiet = roster.Family.InChildQuietHours(now);
            var invited = roster.People.Values
                .Where(p => p.Identity != me.Identity && p.Reachable && (p.IsParent || p.Relative || (p.ChildId is not null && !quiet)))
                .Select(p => p.Identity).ToList();
            call = new Call(me.FamilyId, CallKind.Family, video, me.Identity, null, invited, now);
        }
        else
        {
            var target = Resolve(roster, to);
            if (target is null || target.Identity == me.Identity || !CanCall(roster, me, target))
            {
                throw new NotFoundException("call.contact_not_found", "This person cannot be called.");
            }

            if (target.ChildId is not null && roster.Family.InChildQuietHours(now))
            {
                throw new DomainException("call.child_quiet_hours", "Children's phones do not ring at night.");
            }

            call = new Call(me.FamilyId, CallKind.Direct, video, me.Identity, target.Identity, [target.Identity], now);
        }

        db.Calls.Add(call);
        await db.SaveChangesAsync(ct);
        var dto = ToDto(call, roster);
        await AnnounceAsync(call, dto, ct);
        await RingAsync(call, roster, ct);
        return Join(call, dto, roster, me.Identity);
    }

    public async Task<CallDto> GetAsync(Party me, Guid callId, CancellationToken ct)
    {
        var call = await FindAsync(me, callId, ct);
        if (call.Expire(clock.GetUtcNow()))
        {
            await SaveAndAnnounceAsync(call, ct);
        }

        return ToDto(call, await RosterAsync(me.FamilyId, ct));
    }

    public async Task<CallJoinDto> AcceptAsync(Party me, Guid callId, CancellationToken ct)
    {
        if (!tokens.Options.Configured)
        {
            throw new CallsUnavailableException();
        }

        var call = await FindAsync(me, callId, ct);
        var now = clock.GetUtcNow();
        call.Expire(now);
        call.Accept(me.Identity, now);
        await db.SaveChangesAsync(ct);
        var roster = await RosterAsync(me.FamilyId, ct);
        var dto = ToDto(call, roster);
        await AnnounceAsync(call, dto, ct);
        return Join(call, dto, roster, me.Identity);
    }

    public async Task<CallDto> DeclineAsync(Party me, Guid callId, CancellationToken ct)
    {
        var call = await FindAsync(me, callId, ct);
        call.Decline(me.Identity, clock.GetUtcNow());
        return await SaveAndAnnounceAsync(call, ct);
    }

    public async Task<CallDto> LeaveAsync(Party me, Guid callId, CancellationToken ct)
    {
        var call = await FindAsync(me, callId, ct);
        call.Leave(me.Identity, clock.GetUtcNow());
        return await SaveAndAnnounceAsync(call, ct);
    }

    /// <summary>Calls ringing for the caller or that they are in: an app that comes back to the foreground (or a child's
    /// phone, which has no live channel) shows the incoming call screen from this.</summary>
    public async Task<IReadOnlyList<CallDto>> OpenAsync(Party me, CancellationToken ct)
    {
        var since = clock.GetUtcNow() - Call.MaxLength;
        var calls = await db.Calls.Where(c => c.FamilyId == me.FamilyId && c.CreatedAt > since
                                              && (c.Status == CallStatus.Ringing || c.Status == CallStatus.Active)
                                              && (c.CallerIdentity == me.Identity || c.Invited.Contains(me.Identity)))
            .OrderByDescending(c => c.CreatedAt).ToListAsync(ct);
        if (calls.Count == 0)
        {
            // Children's and Kolay mod phones ask every few seconds and almost never have a call: skip the roster.
            return [];
        }

        var now = clock.GetUtcNow();
        var changed = calls.Where(c => c.Expire(now)).ToList();
        if (changed.Count > 0)
        {
            await db.SaveChangesAsync(ct);
        }

        var roster = await RosterAsync(me.FamilyId, ct);
        foreach (var c in changed)
        {
            await AnnounceAsync(c, ToDto(c, roster), ct);
        }

        return calls.Where(c => c.IsOpen && !c.Declined.Contains(me.Identity)).Select(c => ToDto(c, roster)).ToList();
    }

    /// <summary>The caller's calls, newest first. <c>with</c> narrows to the family calls ("family") or the direct
    /// calls with one adult (their user id) or child ("child:{id}"): the call cards of a chat. Any other key has none.</summary>
    public async Task<IReadOnlyList<CallDto>> HistoryAsync(Party me, string? with, int limit, CancellationToken ct)
    {
        limit = Math.Clamp(limit, 1, 100);
        var query = db.Calls.AsNoTracking().Where(c => c.FamilyId == me.FamilyId && (c.CallerIdentity == me.Identity || c.Invited.Contains(me.Identity)));
        if (with == FamilyTarget)
        {
            query = query.Where(c => c.Kind == CallKind.Family);
        }
        else if (Guid.TryParse(with, out var other))
        {
            var o = CallIdentity.Adult(other);
            query = query.Where(c => c.Kind == CallKind.Direct && (c.CallerIdentity == o || c.CalleeIdentity == o));
        }
        else if (with?.StartsWith(ChildPrefix, StringComparison.Ordinal) == true && Guid.TryParse(with[ChildPrefix.Length..], out var child))
        {
            var o = CallIdentity.Child(child);
            query = query.Where(c => c.Kind == CallKind.Direct && (c.CallerIdentity == o || c.CalleeIdentity == o));
        }
        else if (!string.IsNullOrEmpty(with))
        {
            // A chat without calls (the children's chats with each other) or an unknown key: no call cards.
            return [];
        }

        var calls = await query.OrderByDescending(c => c.CreatedAt).Take(limit).ToListAsync(ct);
        var roster = await RosterAsync(me.FamilyId, ct);
        return calls.Select(c => ToDto(c, roster)).ToList();
    }

    public async Task<CallSettingsDto> SettingsAsync(Guid familyId, CancellationToken ct)
    {
        var f = await db.Families.AsNoTracking().FirstAsync(f => f.Id == familyId, ct);
        return new CallSettingsDto(f.CaregiverCanCallChildren, f.ChildCallQuietHours, f.SiblingChat);
    }

    public async Task<CallSettingsDto> SaveSettingsAsync(Guid familyId, CallSettingsDto request, CancellationToken ct)
    {
        var f = await db.Families.FirstAsync(f => f.Id == familyId, ct);
        f.SetCallSettings(request.CaregiverCanCallChildren, request.ChildQuietHours, request.SiblingChat);
        await db.SaveChangesAsync(ct);
        return new CallSettingsDto(f.CaregiverCanCallChildren, f.ChildCallQuietHours, f.SiblingChat);
    }

    /// <summary>The media server reports a participant left (app killed, network gone) or the room closed.</summary>
    public async Task HandleWebhookAsync(string body, CancellationToken ct)
    {
        using var json = JsonDocument.Parse(body);
        var root = json.RootElement;
        var kind = root.TryGetProperty("event", out var e) ? e.GetString() : null;
        var room = root.TryGetProperty("room", out var r) && r.TryGetProperty("name", out var n) ? n.GetString() : null;
        if (room is null || !room.StartsWith("hally-", StringComparison.Ordinal) || !Guid.TryParseExact(room[6..], "N", out var callId))
        {
            return;
        }

        var call = await db.Calls.FirstOrDefaultAsync(c => c.Id == callId, ct);
        if (call is null || !call.IsOpen)
        {
            return;
        }

        var now = clock.GetUtcNow();
        if (kind == "room_finished")
        {
            call.Finish(now);
        }
        else if (kind == "participant_left" && root.TryGetProperty("participant", out var p) && p.TryGetProperty("identity", out var id)
                 && id.GetString() is { } identity)
        {
            call.Leave(identity, now);
        }
        else
        {
            return;
        }

        await SaveAndAnnounceAsync(call, ct);
    }

    /// <summary>Every minute: calls that rang too long become missed (with a missed-call notification).</summary>
    public async Task SweepAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var ringingBefore = now - Call.RingFor;
        var activeBefore = now - Call.MaxLength;
        var calls = await db.Calls.Where(c => (c.Status == CallStatus.Ringing && c.CreatedAt <= ringingBefore)
                                              || (c.Status == CallStatus.Active && c.AnsweredAt <= activeBefore)).Take(200).ToListAsync(ct);
        foreach (var call in calls)
        {
            if (call.Expire(now))
            {
                await SaveAndAnnounceAsync(call, ct);
            }
        }
    }

    private CallJoinDto Join(Call call, CallDto dto, Roster roster, string identity)
    {
        var name = roster.People.TryGetValue(identity, out var p) ? p.Name : "";
        return new CallJoinDto(dto, tokens.Options.LiveKitUrl, tokens.Create(identity, name, call.RoomName), call.RoomName, identity);
    }

    private async Task<Call> FindAsync(Party me, Guid callId, CancellationToken ct)
    {
        var call = await db.Calls.FirstOrDefaultAsync(c => c.Id == callId && c.FamilyId == me.FamilyId, ct);
        if (call is null || !call.Involves(me.Identity))
        {
            throw new NotFoundException("call.not_found", "Call not found.");
        }

        return call;
    }

    private async Task<CallDto> SaveAndAnnounceAsync(Call call, CancellationToken ct)
    {
        var wasOpen = db.Entry(call).Property(c => c.Status).OriginalValue is CallStatus.Ringing or CallStatus.Active;
        await db.SaveChangesAsync(ct);
        var roster = await RosterAsync(call.FamilyId, ct);
        var dto = ToDto(call, roster);
        await AnnounceAsync(call, dto, ct);
        if (wasOpen && !call.IsOpen)
        {
            await StopRingingAsync(call, roster, ct);
        }

        return dto;
    }

    /// <summary>A parent calls everyone. A caregiver calls the parents, and the children only if allowed and in their scope.
    /// A family member (grandparent etc.) calls the parents and the children in their scope without that setting.
    /// A child's phone calls back everyone who may call it (parents, family members who see it, and allowed caregivers). Children's phones need to be paired.</summary>
    private static bool CanCall(Roster roster, Party me, Person target)
    {
        if (!target.Reachable)
        {
            return false;
        }

        if (me.IsChild)
        {
            // Same rule as a child chat (Family.MayReachChild): parents, family members who see the child, and
            // caregivers who see the child when the parents allow it. Never another child.
            return target.UserId is not null
                   && (target.IsParent || (target.Sees(me.ChildId!.Value) && (target.Relative || roster.Family.CaregiverCanCallChildren)));
        }

        if (me.IsParent || target.IsParent)
        {
            return true;
        }

        if (target.ChildId is not { } child || !(me.ChildScope is null || me.ChildScope.Contains(child)))
        {
            return false;
        }

        var meRelative = roster.People.TryGetValue(me.Identity, out var self) && self.Relative;
        return meRelative || roster.Family.CaregiverCanCallChildren;
    }

    /// <summary>Whether a person may be called back or rung at all is <see cref="CanCall"/>; this only maps the target.</summary>
    private static Person? Resolve(Roster roster, string to)
    {
        if (to.StartsWith(ChildPrefix, StringComparison.Ordinal) && Guid.TryParse(to[ChildPrefix.Length..], out var child))
        {
            return roster.People.GetValueOrDefault(CallIdentity.Child(child));
        }

        return Guid.TryParse(to, out var user) ? roster.People.GetValueOrDefault(CallIdentity.Adult(user)) : null;
    }

    private async Task<Roster> RosterAsync(Guid familyId, CancellationToken ct)
    {
        var family = await db.Families.AsNoTracking().Include(f => f.Members).Include(f => f.Children).FirstAsync(f => f.Id == familyId, ct);
        var userIds = family.Members.Select(m => m.UserId).ToList();
        var names = await db.Users.AsNoTracking().Where(u => userIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        var paired = await db.ChildDevices.AsNoTracking().Where(d => d.FamilyId == familyId && d.RevokedAt == null)
            .Select(d => d.ChildId).Distinct().ToListAsync(ct);
        var now = clock.GetUtcNow();
        var people = new Dictionary<string, Person>();
        foreach (var m in family.Members)
        {
            var id = CallIdentity.Adult(m.UserId);
            var relative = !m.IsParent && m.Kinship is not null;
            people[id] = new Person(id, names.GetValueOrDefault(m.UserId, ""), m.IsParent ? "Parent" : relative ? "Relative" : m.Role.ToString(), m.UserId,
                null, m.Role, m.HasAccess(now), relative, m.IsParent ? null : m.ChildIds is { Count: > 0 } ids ? ids.ToHashSet() : null);
        }

        foreach (var c in family.Children)
        {
            var id = CallIdentity.Child(c.Id);
            people[id] = new Person(id, c.FirstName, "Child", null, c.Id, null, paired.Contains(c.Id));
        }

        return new Roster(family, people);
    }

    private static CallDto ToDto(Call c, Roster roster)
    {
        CallPartyDto Party(string identity) => roster.People.TryGetValue(identity, out var p)
            ? p.Dto
            : new CallPartyDto(identity, "", CallIdentity.TryParse(identity, out var isChild, out _) && isChild ? "Child" : "Former", null, null);

        return new CallDto(c.Id, c.FamilyId, c.Kind.ToString(), c.Video, c.Status.ToString(), Party(c.CallerIdentity),
            c.CalleeIdentity is { } callee ? Party(callee) : null, c.Invited, c.InCall, c.CreatedAt, c.AnsweredAt, c.EndedAt, c.DurationSeconds);
    }

    /// <summary>Live channel: every adult in the call (children's phones have no live channel and poll instead).</summary>
    private async Task AnnounceAsync(Call call, CallDto dto, CancellationToken ct)
    {
        try
        {
            var e = new CallEvent(call.FamilyId, dto);
            foreach (var identity in call.Invited.Append(call.CallerIdentity))
            {
                if (CallIdentity.TryParse(identity, out var isChild, out var userId) && !isChild)
                {
                    await hub.Clients.Group(ChatHub.UserGroup(userId)).CallChanged(e);
                }
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Realtime call event failed");
        }
    }

    /// <summary>Rings the invited phones. Android gets a data message and shows a full-screen incoming call; iPhone gets
    /// a normal alert until VoIP push (CallKit) is set up.</summary>
    private async Task RingAsync(Call call, Roster roster, CancellationToken ct)
    {
        var callerName = roster.People.GetValueOrDefault(call.CallerIdentity)?.Name ?? "";
        await PushAsync(call, roster, call.Invited, locale =>
        {
            var title = call.Kind == CallKind.Family ? $"{callerName} · {roster.Family.Name}" : callerName;
            var body = Texts.Get(locale, call.Kind == CallKind.Family ? "call.incoming.family" : call.Video ? "call.incoming.video" : "call.incoming.voice");
            return new PushMessage(title, body, Data(call, "CallIncoming", callerName), AppDrawsOnAndroid: true);
        }, ct);
    }

    /// <summary>When a call ends: stops the ringing screens, and tells whoever never answered that they missed it.</summary>
    private async Task StopRingingAsync(Call call, Roster roster, CancellationToken ct)
    {
        var callerName = roster.People.GetValueOrDefault(call.CallerIdentity)?.Name ?? "";
        var missedBy = call.Status == CallStatus.Missed
            ? call.Invited.Where(i => !call.Declined.Contains(i)).ToList()
            : [];
        var stop = call.Invited.Except(missedBy).ToList();
        await PushAsync(call, roster, stop, _ => new PushMessage("", "", Data(call, "CallEnded", callerName), Silent: true), ct);
        await PushAsync(call, roster, missedBy, locale => new PushMessage(callerName,
            Texts.Get(locale, call.Video ? "call.missed.video" : "call.missed.voice"), Data(call, "CallMissed", callerName)), ct);
    }

    private static Dictionary<string, string> Data(Call call, string kind, string callerName) => new()
    {
        ["kind"] = kind,
        ["familyId"] = call.FamilyId.ToString(),
        ["callId"] = call.Id.ToString(),
        ["callKind"] = call.Kind.ToString(),
        ["video"] = call.Video ? "1" : "0",
        ["callerName"] = callerName,
        ["callerIdentity"] = call.CallerIdentity,
    };

    /// <summary>A ringing call goes to an iPhone's VoIP token (CallKit rings even when the app is closed) instead of its
    /// normal push, so it does not ring twice. Everything else (ended, missed) uses the normal push: iOS requires every
    /// VoIP push to show a new call. Each VoIP token keeps its phone's normal token for when Apple does not take it.</summary>
    private (List<string> Fcm, List<(string Voip, string? Fcm)> Voip) Split(IEnumerable<(string? Token, string? Voip)> phones, PushMessage message)
    {
        // Until the APNs key is set, iPhones get the call through the normal push as before.
        var ring = voip.Configured && message.Data.GetValueOrDefault("kind") == "CallIncoming";
        var fcm = new List<string>();
        var viaVoip = new List<(string, string?)>();
        foreach (var (token, voipToken) in phones)
        {
            if (ring && voipToken is not null)
            {
                viaVoip.Add((voipToken, token));
            }
            else if (token is not null)
            {
                fcm.Add(token);
            }
        }

        return (fcm, viaVoip);
    }

    /// <summary>Rings iPhones through VoIP; a phone Apple did not take (bad key, sandbox token, outage) gets the call as a
    /// normal push instead, so it still shows. Returns the dead VoIP tokens and the dead normal tokens.</summary>
    private async Task<(IReadOnlyList<string> DeadVoip, IReadOnlyList<string> DeadFcm)> RingVoipAsync(
        List<(string Voip, string? Fcm)> phones, PushMessage message, CancellationToken ct)
    {
        if (phones.Count == 0)
        {
            return ([], []);
        }

        var result = await voip.SendAsync(phones.Select(p => p.Voip).ToList(), Ringing(message), ct);
        var fallback = phones.Where(p => p.Fcm is not null && result.Undelivered.Contains(p.Voip)).Select(p => p.Fcm!).Distinct().ToList();
        IReadOnlyList<string> deadFcm = fallback.Count > 0 ? await push.SendAsync(fallback, message, ct) : [];
        return (result.Invalid, deadFcm);
    }

    private static VoipCall Ringing(PushMessage m) => new(
        Guid.Parse(m.Data["callId"]), Guid.Parse(m.Data["familyId"]), m.Title, m.Data.GetValueOrDefault("callerName") ?? "",
        m.Data.GetValueOrDefault("video") == "1", m.Data.GetValueOrDefault("callKind") ?? "", m.Data.GetValueOrDefault("callerIdentity") ?? "");

    private async Task PushAsync(Call call, Roster roster, IReadOnlyCollection<string> identities, Func<string?, PushMessage> build, CancellationToken ct)
    {
        if (identities.Count == 0)
        {
            return;
        }

        try
        {
            var userIds = new List<Guid>();
            var childIds = new List<Guid>();
            foreach (var identity in identities)
            {
                if (CallIdentity.TryParse(identity, out var isChild, out var id))
                {
                    (isChild ? childIds : userIds).Add(id);
                }
            }

            var invalid = new List<string>();
            if (userIds.Count > 0)
            {
                var locales = await db.Users.AsNoTracking().Where(u => userIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.Locale, ct);
                var devices = await db.Devices.AsNoTracking().Where(d => userIds.Contains(d.UserId)).ToListAsync(ct);
                var deadVoip = new List<string>();
                foreach (var group in devices.GroupBy(d => d.UserId))
                {
                    var message = build(locales.GetValueOrDefault(group.Key));
                    var (fcm, voipTokens) = Split(group.Select(d => (d.Token, d.VoipToken)), message);
                    invalid.AddRange(await push.SendAsync(fcm, message, ct));
                    var (dead, deadFallback) = await RingVoipAsync(voipTokens, message, ct);
                    deadVoip.AddRange(dead);
                    invalid.AddRange(deadFallback);
                }

                if (deadVoip.Count > 0)
                {
                    await db.Devices.Where(d => deadVoip.Contains(d.VoipToken!)).ExecuteUpdateAsync(x => x.SetProperty(d => d.VoipToken, (string?)null), ct);
                }
            }

            if (childIds.Count > 0)
            {
                // A child's phone speaks the family's language: use the first parent's.
                var parent = roster.People.Values.FirstOrDefault(p => p.Role is FamilyRole.Owner)?.UserId;
                var locale = parent is { } pid ? await db.Users.AsNoTracking().Where(u => u.Id == pid).Select(u => u.Locale).FirstOrDefaultAsync(ct) : null;
                var phones = await db.ChildDevices.AsNoTracking()
                    .Where(d => childIds.Contains(d.ChildId) && d.FamilyId == call.FamilyId && d.RevokedAt == null && (d.PushToken != null || d.VoipToken != null))
                    .Select(d => new { d.PushToken, d.VoipToken }).ToListAsync(ct);
                if (phones.Count > 0)
                {
                    var message = build(locale);
                    var (fcm, voipTokens) = Split(phones.Select(p => (p.PushToken, p.VoipToken)), message);
                    var bad = new List<string>();
                    if (fcm.Count > 0)
                    {
                        bad.AddRange(await push.SendAsync(fcm, message, ct));
                    }

                    var (badVoip, badFallback) = await RingVoipAsync(voipTokens, message, ct);
                    bad.AddRange(badFallback);
                    if (bad.Count > 0)
                    {
                        await db.ChildDevices.Where(d => bad.Contains(d.PushToken!)).ExecuteUpdateAsync(s => s.SetProperty(d => d.PushToken, (string?)null), ct);
                    }

                    if (badVoip.Count > 0)
                    {
                        await db.ChildDevices.Where(d => badVoip.Contains(d.VoipToken!)).ExecuteUpdateAsync(s => s.SetProperty(d => d.VoipToken, (string?)null), ct);
                    }
                }
            }

            if (invalid.Count > 0)
            {
                await db.Devices.Where(d => invalid.Contains(d.Token)).ExecuteDeleteAsync(ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Call push failed");
        }
    }
}

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[CaregiverAllowed]
[Route("api/v1/families/{familyId:guid}/calls")]
public class CallsController(CallService calls) : ControllerBase
{
    private CallService.Party Me(Guid familyId) => CallService.Party.Adult(familyId, User.UserId(), HttpContext.Access());

    [HttpGet("contacts")]
    public Task<IReadOnlyList<CallContactDto>> Contacts(Guid familyId, CancellationToken ct) => calls.ContactsAsync(Me(familyId), ct);

    [HttpPost]
    [ProducesResponseType<CallJoinDto>(201)]
    public async Task<IActionResult> Start(Guid familyId, StartCallRequest request, CancellationToken ct) =>
        StatusCode(201, await calls.StartAsync(Me(familyId), request.To, request.Video, ct));

    [HttpGet]
    public Task<IReadOnlyList<CallDto>> History(Guid familyId, [FromQuery] string? with, [FromQuery] int limit = 50, CancellationToken ct = default) =>
        calls.HistoryAsync(Me(familyId), with, limit, ct);

    [HttpGet("open")]
    public Task<IReadOnlyList<CallDto>> Open(Guid familyId, CancellationToken ct) => calls.OpenAsync(Me(familyId), ct);

    [HttpGet("{callId:guid}")]
    public Task<CallDto> Get(Guid familyId, Guid callId, CancellationToken ct) => calls.GetAsync(Me(familyId), callId, ct);

    [HttpPost("{callId:guid}/accept")]
    public Task<CallJoinDto> Accept(Guid familyId, Guid callId, CancellationToken ct) => calls.AcceptAsync(Me(familyId), callId, ct);

    [HttpPost("{callId:guid}/decline")]
    public Task<CallDto> Decline(Guid familyId, Guid callId, CancellationToken ct) => calls.DeclineAsync(Me(familyId), callId, ct);

    [HttpPost("{callId:guid}/leave")]
    public Task<CallDto> Leave(Guid familyId, Guid callId, CancellationToken ct) => calls.LeaveAsync(Me(familyId), callId, ct);
}

/// <summary>"Kim kimi arayabilir": parents only (writing); everyone in the family can read it.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/call-settings")]
public class CallSettingsController(CallService calls) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet]
    public Task<CallSettingsDto> Get(Guid familyId, CancellationToken ct) => calls.SettingsAsync(familyId, ct);

    [HttpPut]
    public Task<CallSettingsDto> Put(Guid familyId, CallSettingsDto request, CancellationToken ct) => calls.SaveSettingsAsync(familyId, request, ct);
}

/// <summary>The child's phone (child mode): call the parents, answer their calls.</summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.Policy)]
[Route("api/v1/child/calls")]
public class ChildCallsController(CallService calls) : ControllerBase
{
    private CallService.Party Me => CallService.Party.Child(User.ChildFamilyId(), User.ChildId());

    [HttpGet("contacts")]
    public Task<IReadOnlyList<CallContactDto>> Contacts(CancellationToken ct) => calls.ContactsAsync(Me, ct);

    [HttpPost]
    [ProducesResponseType<CallJoinDto>(201)]
    public async Task<IActionResult> Start(ChildStartCallRequest request, CancellationToken ct) =>
        StatusCode(201, await calls.StartAsync(Me, request.To.ToString(), request.Video, ct));

    [HttpGet("open")]
    public Task<IReadOnlyList<CallDto>> Open(CancellationToken ct) => calls.OpenAsync(Me, ct);

    [HttpGet("{callId:guid}")]
    public Task<CallDto> Get(Guid callId, CancellationToken ct) => calls.GetAsync(Me, callId, ct);

    [HttpPost("{callId:guid}/accept")]
    public Task<CallJoinDto> Accept(Guid callId, CancellationToken ct) => calls.AcceptAsync(Me, callId, ct);

    [HttpPost("{callId:guid}/decline")]
    public Task<CallDto> Decline(Guid callId, CancellationToken ct) => calls.DeclineAsync(Me, callId, ct);

    [HttpPost("{callId:guid}/leave")]
    public Task<CallDto> Leave(Guid callId, CancellationToken ct) => calls.LeaveAsync(Me, callId, ct);
}

/// <summary>The child's phone registers its push token so a parent's call can ring it.</summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.Policy)]
[Route("api/v1/child/push-token")]
public class ChildPushTokenController(HallyDbContext db) : ControllerBase
{
    [HttpPut]
    public async Task<IActionResult> Put(ChildPushTokenRequest request, CancellationToken ct)
    {
        var deviceId = Guid.Parse(User.FindFirst(ChildDeviceAuth.DeviceIdClaim)!.Value);
        var device = await db.ChildDevices.FirstAsync(d => d.Id == deviceId, ct);
        device.SetPushToken(request.Token);
        device.SetVoipToken(request.VoipToken);
        await db.SaveChangesAsync(ct);
        return NoContent();
    }
}

/// <summary>LiveKit webhooks (participant left, room finished), so a call ends even when no app hung up.</summary>
[ApiController]
[AllowAnonymous]
[Route("api/v1/livekit/webhook")]
public class LiveKitWebhookController(CallService calls, LiveKitTokens tokens) : ControllerBase
{
    [HttpPost]
    [Consumes("application/webhook+json", "application/json")]
    public async Task<IActionResult> Post(CancellationToken ct)
    {
        using var reader = new StreamReader(Request.Body);
        var body = await reader.ReadToEndAsync(ct);
        if (!await tokens.VerifyWebhookAsync(Request.Headers.Authorization.ToString(), body))
        {
            return Unauthorized();
        }

        await calls.HandleWebhookAsync(body, ct);
        return Ok();
    }
}
