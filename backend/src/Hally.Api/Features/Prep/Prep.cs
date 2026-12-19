using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Events;
using Hally.Api.Features.Notifications;
using Hally.Api.Features.School;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Domain.Planning;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Prep;

public record PrepEventDto(Guid Id, string Title);

/// <param name="ReminderTime">"20:00" the evening before, or null for no reminder.</param>
public record PrepTemplateDto(
    Guid Id,
    string Title,
    string Emoji,
    IReadOnlyList<string> Items,
    string? Keyword,
    IReadOnlyList<PrepEventDto> Events,
    string? ReminderTime,
    bool ChildPhone);

public record PrepTemplateRequest(string Title, string? Emoji, IReadOnlyList<string>? Items, string? Keyword, string? ReminderTime, bool ChildPhone = true);

/// <param name="DoneBy">First name of whoever ticked it (an adult or the child).</param>
public record PrepItemDto(Guid Id, string Text, bool Done, string? DoneBy, bool DoneByChild);

/// <param name="StartsAt">The event occurrence's start, for a list made for an event.</param>
/// <param name="DropOff">Who takes the child to the event ("Kim götürecek?"), when someone took it.</param>
public record PrepListDto(
    Guid Id,
    Guid? TemplateId,
    string Title,
    string Emoji,
    DateOnly Day,
    Guid? EventId,
    string? EventTitle,
    DateTimeOffset? StartsAt,
    IReadOnlyList<Guid> ChildIds,
    bool ChildPhone,
    DateTimeOffset? CompletedAt,
    IReadOnlyList<PrepItemDto> Items,
    string? DropOff,
    string? PickUp);

public record NewPrepListRequest(Guid TemplateId, DateOnly Day, IReadOnlyList<Guid>? ChildIds);

public record PrepCheckRequest(bool Done);

public record PrepItemRequest(string Text);

public class PrepTemplateRequestValidator : AbstractValidator<PrepTemplateRequest>
{
    public PrepTemplateRequestValidator()
    {
        RuleFor(x => x.Title).NotEmpty().MaximumLength(PrepTemplate.MaxTitle);
        RuleFor(x => x.Keyword).MaximumLength(PrepTemplate.MaxKeyword);
        RuleFor(x => x.Items).Must(i => i is null || i.Count <= PrepTemplate.MaxItems);
        RuleForEach(x => x.Items).MaximumLength(PrepTemplate.MaxItemLength);
        RuleFor(x => x.ReminderTime).Matches("^([01][0-9]|2[0-3]):[0-5][0-9]$").When(x => x.ReminderTime is not null);
    }
}

public class PrepItemRequestValidator : AbstractValidator<PrepItemRequest>
{
    public PrepItemRequestValidator() => RuleFor(x => x.Text).NotEmpty().MaximumLength(PrepTemplate.MaxItemLength);
}

/// <summary>
/// Hazırlık listeleri: packing-list templates that attach to events (by a word in the title or by hand) and become a
/// fresh list for each occurrence day. Parents, caregivers and the child tick items; the evening before, parents get
/// one "Yarın için hazırla" that also covers the timetable's school bags.
/// </summary>
public class PrepService(HallyDbContext db, SchoolReader school, NotificationPublisher publisher, TimeProvider clock, ILogger<PrepService> logger)
{
    public const int MaxRangeDays = 14;

    /// <summary>The five built-in templates, made in the first viewer's language.</summary>
    public static readonly (string Key, string Emoji)[] BuiltIns =
        [("swim", "🏊"), ("holiday", "🧳"), ("hospital", "🏥"), ("school", "🏫"), ("party", "🎈")];

    public async Task<IReadOnlyList<PrepTemplateDto>> TemplatesAsync(Guid familyId, Guid callerId, FamilyAccessInfo access, CancellationToken ct)
    {
        await SeedAsync(familyId, callerId, ct);
        var templates = await db.PrepTemplates.AsNoTracking().Where(t => t.FamilyId == familyId && !t.Archived).OrderBy(t => t.CreatedAt).ToListAsync(ct);
        return await TemplateDtosAsync(templates, access, ct);
    }

    public async Task<PrepTemplateDto> SaveTemplateAsync(Guid familyId, Guid? id, PrepTemplateRequest request, CancellationToken ct)
    {
        PrepTemplate template;
        if (id is { } existing)
        {
            template = await db.PrepTemplates.FirstOrDefaultAsync(t => t.Id == existing && t.FamilyId == familyId && !t.Archived, ct)
                       ?? throw new NotFoundException("prep.not_found", "List not found.");
        }
        else
        {
            if (await db.PrepTemplates.CountAsync(t => t.FamilyId == familyId && !t.Archived, ct) >= PrepTemplate.MaxPerFamily)
            {
                throw new DomainException("prep.too_many", $"A family can keep at most {PrepTemplate.MaxPerFamily} lists.");
            }

            template = new PrepTemplate(familyId, clock.GetUtcNow());
            db.PrepTemplates.Add(template);
        }

        TimeOnly? reminder = request.ReminderTime is { } r ? TimeOnly.ParseExact(r, "HH:mm") : null;
        template.Update(request.Title, request.Emoji, request.Items, request.Keyword, reminder, request.ChildPhone);
        await db.SaveChangesAsync(ct);
        await DropStaleAsync(familyId, ct);
        return (await TemplateDtosAsync([template], null, ct))[0];
    }

    /// <summary>Hides the template; its untouched upcoming lists go with it.</summary>
    public async Task DeleteTemplateAsync(Guid familyId, Guid id, CancellationToken ct)
    {
        var template = await db.PrepTemplates.FirstOrDefaultAsync(t => t.Id == id && t.FamilyId == familyId && !t.Archived, ct)
                       ?? throw new NotFoundException("prep.not_found", "List not found.");
        template.Archive();
        await db.SaveChangesAsync(ct);
        await DropStaleAsync(familyId, ct);
    }

    /// <summary>"Hazırlık ekle" on an event: every occurrence of it gets this list.</summary>
    public async Task<PrepTemplateDto> AttachAsync(Guid familyId, Guid templateId, Guid eventId, bool attach, CancellationToken ct)
    {
        var template = await db.PrepTemplates.FirstOrDefaultAsync(t => t.Id == templateId && t.FamilyId == familyId && !t.Archived, ct)
                       ?? throw new NotFoundException("prep.not_found", "List not found.");
        if (!await db.Events.AnyAsync(e => e.Id == eventId && e.FamilyId == familyId, ct))
        {
            throw new NotFoundException("event.not_found", "Event not found.");
        }

        if (attach)
        {
            template.Attach(eventId);
        }
        else
        {
            template.Detach(eventId);
        }

        await db.SaveChangesAsync(ct);
        await DropStaleAsync(familyId, ct);
        return (await TemplateDtosAsync([template], null, ct))[0];
    }

    public async Task<IReadOnlyList<PrepListDto>> ListsAsync(Guid familyId, DateOnly from, DateOnly to, FamilyAccessInfo access, CancellationToken ct)
    {
        if (to < from || to.DayNumber - from.DayNumber > MaxRangeDays)
        {
            throw new DomainException("prep.range_invalid", $"Ask for at most {MaxRangeDays} days.");
        }

        var tz = await db.FamilyTimeZoneAsync(familyId, ct);
        var lists = await LoadAsync(familyId, from, to, tz, ct);
        return (await DtosAsync(familyId, lists, tz, ct)).Where(l => access.SeesTagged(l.ChildIds)).ToList();
    }

    /// <summary>A list made by hand from a template, e.g. "Tatil bavulu" for Friday.</summary>
    public async Task<PrepListDto> CreateListAsync(Guid familyId, NewPrepListRequest request, CancellationToken ct)
    {
        var template = await db.PrepTemplates.AsNoTracking().FirstOrDefaultAsync(t => t.Id == request.TemplateId && t.FamilyId == familyId && !t.Archived, ct)
                       ?? throw new NotFoundException("prep.not_found", "List not found.");
        var childIds = (request.ChildIds ?? []).Distinct().ToList();
        if (childIds.Count > 0 && await db.Children.CountAsync(c => c.FamilyId == familyId && childIds.Contains(c.Id), ct) != childIds.Count)
        {
            throw new NotFoundException("child.not_found", "Child not found.");
        }

        var list = new PrepList(familyId, template, request.Day, null, childIds, clock.GetUtcNow());
        db.PrepLists.Add(list);
        await db.SaveChangesAsync(ct);
        return await OneAsync(familyId, list, ct);
    }

    public async Task DismissAsync(Guid familyId, Guid listId, CancellationToken ct)
    {
        var list = await db.PrepLists.FirstOrDefaultAsync(l => l.Id == listId && l.FamilyId == familyId, ct)
                   ?? throw new NotFoundException("prep.not_found", "List not found.");
        if (list.EventId is null)
        {
            db.PrepLists.Remove(list);
        }
        else
        {
            list.Dismiss();
        }

        await db.SaveChangesAsync(ct);
    }

    public async Task<PrepListDto> AddItemAsync(Guid familyId, Guid listId, PrepItemRequest request, FamilyAccessInfo access, CancellationToken ct)
    {
        var list = await FindAsync(familyId, listId, access, ct);
        db.PrepItems.Add(list.AddItem(request.Text));
        await db.SaveChangesAsync(ct);
        return await OneAsync(familyId, list, ct);
    }

    public async Task<PrepListDto> CheckAsync(Guid familyId, Guid listId, Guid itemId, bool done, Guid callerId, FamilyAccessInfo access, CancellationToken ct)
    {
        var list = await FindAsync(familyId, listId, access, ct);
        var completed = list.Check(itemId, done, callerId, null, clock.GetUtcNow());
        await db.SaveChangesAsync(ct);
        if (completed)
        {
            var name = await db.Users.AsNoTracking().Where(u => u.Id == callerId).Select(u => u.DisplayName).FirstAsync(ct);
            await AnnounceDoneAsync(list, name, callerId, ct);
        }

        return await OneAsync(familyId, list, ct);
    }

    /// <summary>The child's phone: today's and tomorrow's lists for them that a parent let them see.</summary>
    public async Task<IReadOnlyList<PrepListDto>> ForChildAsync(Guid familyId, Guid childId, string tz, CancellationToken ct)
    {
        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), tz);
        var lists = await LoadAsync(familyId, today, today.AddDays(1), tz, ct);
        return await DtosAsync(familyId, lists.Where(l => l.ChildPhone && l.ChildIds.Contains(childId) && l.Items.Count > 0).ToList(), tz, ct);
    }

    public async Task<IReadOnlyList<PrepListDto>> ChildCheckAsync(Guid familyId, Guid childId, Guid listId, Guid itemId, bool done, CancellationToken ct)
    {
        var list = await db.PrepLists.FirstOrDefaultAsync(l => l.Id == listId && l.FamilyId == familyId && !l.Dismissed && l.ChildPhone && l.ChildIds.Contains(childId), ct)
                   ?? throw new NotFoundException("prep.not_found", "List not found.");
        var completed = list.Check(itemId, done, null, childId, clock.GetUtcNow());
        await db.SaveChangesAsync(ct);
        if (completed)
        {
            var name = await db.Children.AsNoTracking().Where(c => c.Id == childId).Select(c => c.FirstName).FirstAsync(ct);
            await AnnounceDoneAsync(list, name, null, ct);
        }

        return await ForChildAsync(familyId, childId, await db.FamilyTimeZoneAsync(familyId, ct), ct);
    }

    /// <summary>
    /// True when the family has unfinished lists with a reminder for <paramref name="day"/>: then the evening note is
    /// this service's combined one and the timetable's own "Yarın çantaya" stays quiet.
    /// </summary>
    public async Task<bool> HasEveningListsAsync(Guid familyId, DateOnly day, string tz, CancellationToken ct) =>
        (await LoadAsync(familyId, day, day, tz, ct)).Any(Pending);

    /// <summary>
    /// Every 15 minutes: once the earliest reminder time of tomorrow's open lists (or the timetable's reminder, when
    /// a school bag is open too) has passed, each parent gets one "Yarın için hazırla" naming every open list and bag.
    /// </summary>
    public async Task<int> EveningAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var soon = DateOnly.FromDateTime(now.UtcDateTime).AddDays(3);
        var familyIds = await db.PrepTemplates.AsNoTracking().Where(t => !t.Archived && (t.Keyword != null || t.EventIds.Count > 0)).Select(t => t.FamilyId)
            .Union(db.PrepLists.AsNoTracking().Where(l => l.EventId == null && l.CompletedAt == null && l.Day <= soon).Select(l => l.FamilyId))
            .Distinct().ToListAsync(ct);
        if (familyIds.Count == 0)
        {
            return 0;
        }

        var zones = await db.Families.AsNoTracking().Where(f => familyIds.Contains(f.Id)).ToDictionaryAsync(f => f.Id, f => f.TimeZoneId, ct);
        var added = 0;
        foreach (var familyId in familyIds)
        {
            var tz = zones[familyId];
            var local = FamilyTimeZone.ToFamilyTime(now, tz);
            var today = DateOnly.FromDateTime(local.DateTime);
            var tomorrow = today.AddDays(1);
            var open = (await LoadAsync(familyId, tomorrow, tomorrow, tz, ct)).Where(Pending).ToList();
            if (open.Count == 0)
            {
                continue;
            }

            var plan = await school.PlanAsync(familyId, ct);
            var bags = plan.ReminderTime is null ? [] : (await school.BagsAsync(familyId, plan, await school.BreaksAsync(familyId, today, ct), today, null, ct))
                .Where(b => b.ReadyAt is null).ToList();
            var due = open.Min(l => l.ReminderTime!.Value);
            if (bags.Count > 0 && plan.ReminderTime < due)
            {
                due = plan.ReminderTime.Value;
            }

            if (TimeOnly.FromDateTime(local.DateTime) < due)
            {
                continue;
            }

            var children = await db.Children.AsNoTracking().Where(c => c.FamilyId == familyId).ToDictionaryAsync(c => c.Id, c => c.FirstName, ct);
            var parents = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct);
            foreach (var p in parents)
            {
                var (title, body) = PrepTexts.Evening(p.Locale, open, bags, children);
                if (await publisher.AddAsync(p.Id, familyId, NotificationKind.PrepListsEvening, title, body, null, null,
                        $"prep-evening:{familyId:N}:{tomorrow:yyyyMMdd}:{p.Id:N}", ct))
                {
                    added++;
                }
            }
        }

        if (added > 0)
        {
            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }

        return added;
    }

    private static bool Pending(PrepList l) => l.ReminderTime is not null && l.CompletedAt is null && l.Items.Count > 0;

    /// <summary>"Ela çantasını hazırladı": the parents (except whoever finished it) hear once per list.</summary>
    private async Task AnnounceDoneAsync(PrepList list, string who, Guid? callerId, CancellationToken ct)
    {
        var parents = await db.FamilyMembers.AsNoTracking()
            .Where(m => m.FamilyId == list.FamilyId && m.Role != FamilyRole.Caregiver && m.UserId != callerId)
            .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct);
        var added = false;
        foreach (var p in parents)
        {
            var (title, body) = PrepTexts.Done(p.Locale, list, who);
            added |= await publisher.AddAsync(p.Id, list.FamilyId, NotificationKind.PrepListDone, title, body, null, list.Id, $"prep-done:{list.Id:N}:{p.Id:N}", ct);
        }

        if (added)
        {
            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }
    }

    private async Task<PrepList> FindAsync(Guid familyId, Guid listId, FamilyAccessInfo access, CancellationToken ct)
    {
        var list = await db.PrepLists.FirstOrDefaultAsync(l => l.Id == listId && l.FamilyId == familyId && !l.Dismissed, ct);
        if (list is null || !access.SeesTagged(list.ChildIds))
        {
            throw new NotFoundException("prep.not_found", "List not found.");
        }

        return list;
    }

    /// <summary>
    /// The lists for the days, after making the missing ones for events that match a template (from today on).
    /// Dismissed lists are left out.
    /// </summary>
    private async Task<List<PrepList>> LoadAsync(Guid familyId, DateOnly from, DateOnly to, string tz, CancellationToken ct)
    {
        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), tz);
        var start = from < today ? today : from;
        if (start <= to)
        {
            await SeedAsync(familyId, null, ct);
            await EnsureAsync(familyId, start, to, tz, ct);
        }

        return await db.PrepLists.Where(l => l.FamilyId == familyId && l.Day >= from && l.Day <= to && !l.Dismissed)
            .OrderBy(l => l.Day).ThenBy(l => l.CreatedAt).ToListAsync(ct);
    }

    private async Task EnsureAsync(Guid familyId, DateOnly from, DateOnly to, string tz, CancellationToken ct)
    {
        var templates = await db.PrepTemplates.AsNoTracking()
            .Where(t => t.FamilyId == familyId && !t.Archived && (t.Keyword != null || t.EventIds.Count > 0)).ToListAsync(ct);
        if (templates.Count == 0)
        {
            return;
        }

        var occurrences = await OccurrencesAsync(familyId, from, to, tz, ct);
        var existing = (await db.PrepLists.AsNoTracking().Where(l => l.FamilyId == familyId && l.EventId != null && l.Day >= from && l.Day <= to)
                .Select(l => new { l.TemplateId, l.EventId, l.Day }).ToListAsync(ct))
            .Select(l => (l.TemplateId, l.EventId!.Value, l.Day)).ToHashSet();
        var now = clock.GetUtcNow();
        var added = false;
        var order = 0;
        foreach (var (evt, day) in occurrences.OrderBy(o => o.Event.StartsAt))
        {
            foreach (var template in templates.Where(t => t.Items.Count > 0 && t.Matches(evt.Id, evt.Title)))
            {
                if (existing.Add((template.Id, evt.Id, day)))
                {
                    // Lists of a day are shown by creation time: keep them in the events' order.
                    db.PrepLists.Add(new PrepList(familyId, template, day, evt.Id, evt.ChildIds, now.AddMicroseconds(order++)));
                    added = true;
                }
            }
        }

        if (!added)
        {
            return;
        }

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException ex)
        {
            // Two requests made the same list at once: the unique index kept one.
            logger.LogDebug(ex, "Prep list made twice");
            db.ChangeTracker.Clear();
        }
    }

    /// <summary>Upcoming event lists nobody has ticked yet whose template no longer matches (or is gone) are removed.</summary>
    private async Task DropStaleAsync(Guid familyId, CancellationToken ct)
    {
        var tz = await db.FamilyTimeZoneAsync(familyId, ct);
        var today = FamilyTimeZone.LocalDate(clock.GetUtcNow(), tz);
        var lists = await db.PrepLists.Where(l => l.FamilyId == familyId && l.EventId != null && l.Day >= today && !l.Dismissed).ToListAsync(ct);
        if (lists.Count == 0)
        {
            return;
        }

        var templates = await db.PrepTemplates.AsNoTracking().Where(t => t.FamilyId == familyId && !t.Archived).ToDictionaryAsync(t => t.Id, ct);
        var eventIds = lists.Select(l => l.EventId!.Value).Distinct().ToList();
        var titles = await db.Events.AsNoTracking().Where(e => eventIds.Contains(e.Id)).ToDictionaryAsync(e => e.Id, e => e.Title, ct);
        var stale = lists.Where(l => l.Items.All(i => !i.Done)
                                     && (l.TemplateId is not { } t || !templates.TryGetValue(t, out var template)
                                         || !titles.TryGetValue(l.EventId!.Value, out var title) || !template.Matches(l.EventId.Value, title)))
            .ToList();
        if (stale.Count > 0)
        {
            db.PrepLists.RemoveRange(stale);
            await db.SaveChangesAsync(ct);
        }
    }

    private async Task<List<(CalendarEvent Event, DateOnly Day)>> OccurrencesAsync(Guid familyId, DateOnly from, DateOnly to, string tz, CancellationToken ct) =>
        (await db.EventsInRangeAsync(familyId, FamilyTimeZone.StartOfDay(from, tz), FamilyTimeZone.StartOfDay(to.AddDays(1), tz), tz, ct))
        .Select(e => (Event: e, Day: DateOnly.FromDateTime(FamilyTimeZone.ToFamilyTime(e.StartsAt, tz).DateTime)))
        .Where(x => x.Day >= from && x.Day <= to)
        .ToList();

    /// <summary>The built-in templates, once per family, in the caller's language (or the first parent's).</summary>
    private async Task SeedAsync(Guid familyId, Guid? callerId, CancellationToken ct)
    {
        if (await db.PrepTemplates.AnyAsync(t => t.FamilyId == familyId, ct))
        {
            return;
        }

        var locale = callerId is { } id
            ? await db.Users.AsNoTracking().Where(u => u.Id == id).Select(u => u.Locale).FirstOrDefaultAsync(ct)
            : await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver).OrderBy(m => m.CreatedAt)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => u.Locale).FirstOrDefaultAsync(ct);
        var lang = Locales.Normalize(locale);
        var now = clock.GetUtcNow();
        var i = 0;
        foreach (var (key, emoji) in BuiltIns)
        {
            var template = new PrepTemplate(familyId, now.AddMilliseconds(i++));
            var keyword = Texts.TryGet(lang, $"prep.tpl.{key}.keyword");
            template.Update(Texts.Get(lang, $"prep.tpl.{key}.title"), emoji, Texts.Get(lang, $"prep.tpl.{key}.items").Split('|'),
                keyword, PrepTemplate.DefaultReminder, true);
            db.PrepTemplates.Add(template);
        }

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException ex)
        {
            logger.LogDebug(ex, "Prep templates seeded twice");
            db.ChangeTracker.Clear();
        }
    }

    private async Task<List<PrepTemplateDto>> TemplateDtosAsync(IReadOnlyList<PrepTemplate> templates, FamilyAccessInfo? access, CancellationToken ct)
    {
        var ids = templates.SelectMany(t => t.EventIds).Distinct().ToList();
        // A caregiver gets only the events about the children they look after.
        var titles = (await db.Events.AsNoTracking().Where(e => ids.Contains(e.Id)).Select(e => new { e.Id, e.Title, e.ChildIds }).ToListAsync(ct))
            .Where(e => access?.SeesTagged(e.ChildIds) ?? true).ToDictionary(e => e.Id, e => e.Title);
        return templates.Select(t => new PrepTemplateDto(t.Id, t.Title, t.Emoji, t.Items, t.Keyword,
                t.EventIds.Where(titles.ContainsKey).Select(e => new PrepEventDto(e, titles[e])).ToList(), t.ReminderTime?.ToString("HH:mm"), t.ChildPhone))
            .ToList();
    }

    private async Task<PrepListDto> OneAsync(Guid familyId, PrepList list, CancellationToken ct) =>
        (await DtosAsync(familyId, [list], await db.FamilyTimeZoneAsync(familyId, ct), ct))[0];

    private async Task<List<PrepListDto>> DtosAsync(Guid familyId, IReadOnlyList<PrepList> lists, string tz, CancellationToken ct)
    {
        if (lists.Count == 0)
        {
            return [];
        }

        var userIds = lists.SelectMany(l => l.Items).Where(i => i.DoneByUserId != null).Select(i => i.DoneByUserId!.Value).ToList();
        var eventIds = lists.Where(l => l.EventId != null).Select(l => l.EventId!.Value).Distinct().ToList();
        var days = lists.Select(l => l.Day).Distinct().ToList();
        var rides = await db.EventRides.AsNoTracking().Where(r => eventIds.Contains(r.EventId) && days.Contains(r.Day)).ToListAsync(ct);
        userIds.AddRange(rides.Select(r => r.UserId));
        var users = await db.Users.AsNoTracking().Where(u => userIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        var children = await db.Children.AsNoTracking().Where(c => c.FamilyId == familyId).ToDictionaryAsync(c => c.Id, c => c.FirstName, ct);

        // The occurrence's start time: a weekly event's base row has the first week's date.
        var starts = new Dictionary<(Guid, DateOnly), (string Title, DateTimeOffset At)>();
        if (eventIds.Count > 0)
        {
            foreach (var (evt, day) in await OccurrencesAsync(familyId, days.Min(), days.Max(), tz, ct))
            {
                starts.TryAdd((evt.Id, day), (evt.Title, evt.StartsAt));
            }
        }

        string? Holder(PrepList l, RideLeg leg) =>
            rides.FirstOrDefault(r => r.EventId == l.EventId && r.Day == l.Day && r.Leg == leg) is { } r ? users.GetValueOrDefault(r.UserId) : null;

        return lists.Select(l =>
        {
            var occurrence = l.EventId is { } e && starts.TryGetValue((e, l.Day), out var s) ? s : ((string, DateTimeOffset)?)null;
            var items = l.Items.OrderBy(i => i.Position).Select(i => new PrepItemDto(i.Id, i.Text, i.Done,
                i.DoneByUserId is { } u ? users.GetValueOrDefault(u) : i.DoneByChildId is { } c ? children.GetValueOrDefault(c) : null,
                i.DoneByChildId is not null)).ToList();
            return new PrepListDto(l.Id, l.TemplateId, l.Title, l.Emoji, l.Day, l.EventId, occurrence?.Item1, occurrence?.Item2, l.ChildIds, l.ChildPhone,
                l.CompletedAt, items, Holder(l, RideLeg.DropOff), Holder(l, RideLeg.PickUp));
        }).ToList();
    }
}

public static class PrepTexts
{
    public static (string Title, string Body) Evening(string? locale, IReadOnlyList<PrepList> lists, IReadOnlyList<BagDto> bags, IReadOnlyDictionary<Guid, string> children)
    {
        var lang = Locales.Normalize(locale);
        var parts = lists.Select(l =>
        {
            var names = string.Join(", ", l.ChildIds.Select(id => children.GetValueOrDefault(id, "")).Where(n => n.Length > 0));
            var title = names.Length == 0 ? l.Title : $"{l.Title} · {names}";
            return Texts.Get(lang, "prep.evening.list", ("title", title), ("missing", l.Items.Count(i => !i.Done)));
        }).Concat(bags.Select(b => Texts.Get(lang, "prep.evening.bag", ("name", b.ChildName))));
        return (Texts.Get(lang, "prep.evening.title"), string.Join("; ", parts));
    }

    public static (string Title, string Body) Done(string? locale, PrepList list, string who)
    {
        var lang = Locales.Normalize(locale);
        return (Texts.Get(lang, "prep.done.title", ("title", $"{list.Emoji} {list.Title}")), Texts.Get(lang, "prep.done.body", ("name", who)));
    }
}

/// <summary>Parents shape the templates; everyone who sees the child ticks the lists.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}")]
public class PrepController(PrepService prep) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet("prep-templates")]
    public Task<IReadOnlyList<PrepTemplateDto>> Templates(Guid familyId, CancellationToken ct) => prep.TemplatesAsync(familyId, User.UserId(), HttpContext.Access(), ct);

    [HttpPost("prep-templates")]
    [ProducesResponseType<PrepTemplateDto>(201)]
    public async Task<IActionResult> CreateTemplate(Guid familyId, PrepTemplateRequest request, CancellationToken ct) =>
        StatusCode(201, await prep.SaveTemplateAsync(familyId, null, request, ct));

    [HttpPut("prep-templates/{id:guid}")]
    public Task<PrepTemplateDto> UpdateTemplate(Guid familyId, Guid id, PrepTemplateRequest request, CancellationToken ct) =>
        prep.SaveTemplateAsync(familyId, id, request, ct);

    [HttpDelete("prep-templates/{id:guid}")]
    public async Task<IActionResult> DeleteTemplate(Guid familyId, Guid id, CancellationToken ct)
    {
        await prep.DeleteTemplateAsync(familyId, id, ct);
        return NoContent();
    }

    [HttpPut("prep-templates/{id:guid}/events/{eventId:guid}")]
    public Task<PrepTemplateDto> Attach(Guid familyId, Guid id, Guid eventId, CancellationToken ct) => prep.AttachAsync(familyId, id, eventId, true, ct);

    [HttpDelete("prep-templates/{id:guid}/events/{eventId:guid}")]
    public Task<PrepTemplateDto> Detach(Guid familyId, Guid id, Guid eventId, CancellationToken ct) => prep.AttachAsync(familyId, id, eventId, false, ct);

    /// <param name="from">First family-local day.</param>
    /// <param name="to">Last day, at most 14 days after <paramref name="from"/> (default the same day).</param>
    [CaregiverAllowed]
    [HttpGet("prep-lists")]
    public Task<IReadOnlyList<PrepListDto>> Lists(Guid familyId, [FromQuery] DateOnly from, [FromQuery] DateOnly? to, CancellationToken ct) =>
        prep.ListsAsync(familyId, from, to ?? from, HttpContext.Access(), ct);

    [HttpPost("prep-lists")]
    [ProducesResponseType<PrepListDto>(201)]
    public async Task<IActionResult> CreateList(Guid familyId, NewPrepListRequest request, CancellationToken ct) =>
        StatusCode(201, await prep.CreateListAsync(familyId, request, ct));

    [HttpDelete("prep-lists/{id:guid}")]
    public async Task<IActionResult> Dismiss(Guid familyId, Guid id, CancellationToken ct)
    {
        await prep.DismissAsync(familyId, id, ct);
        return NoContent();
    }

    [CaregiverAllowed]
    [HttpPost("prep-lists/{id:guid}/items")]
    public Task<PrepListDto> AddItem(Guid familyId, Guid id, PrepItemRequest request, CancellationToken ct) =>
        prep.AddItemAsync(familyId, id, request, HttpContext.Access(), ct);

    [CaregiverAllowed]
    [HttpPut("prep-lists/{id:guid}/items/{itemId:guid}")]
    public Task<PrepListDto> Check(Guid familyId, Guid id, Guid itemId, PrepCheckRequest request, CancellationToken ct) =>
        prep.CheckAsync(familyId, id, itemId, request.Done, User.UserId(), HttpContext.Access(), ct);
}

/// <summary>The child's phone ticks its own lists.</summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.ChildOnlyPolicy)]
[Route("api/v1/child/prep")]
public class ChildPrepController(PrepService prep) : ControllerBase
{
    [HttpPut("{listId:guid}/items/{itemId:guid}")]
    public Task<IReadOnlyList<PrepListDto>> Check(Guid listId, Guid itemId, PrepCheckRequest request, CancellationToken ct) =>
        prep.ChildCheckAsync(User.ChildFamilyId(), User.ChildId(), listId, itemId, request.Done, ct);
}
