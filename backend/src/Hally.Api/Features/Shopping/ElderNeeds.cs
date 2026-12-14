using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.ChildMode;
using Hally.Api.Features.Elder;
using Hally.Api.Features.Events;
using Hally.Api.Features.Messages;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Domain.Shopping;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Shopping;

/// <param name="State">Open (nobody is bringing it yet), Taken ("Mert getiriyor") or Bought ("Selin aldı").</param>
/// <param name="By">First name of whoever is bringing or bought it.</param>
public record EasyNeedDto(Guid Id, string Text, string? Quantity, bool NeededToday, bool Health, string State, string? By, DateTimeOffset At);

/// <param name="Text">One or more things ("bez, ekmek").</param>
/// <param name="Health">"İlacım bitiyor": a health item, shown only to adults allowed to see health data.</param>
public record EasyNeedRequest(string Text, bool NeededToday = false, bool Health = false);

public class EasyNeedRequestValidator : AbstractValidator<EasyNeedRequest>
{
    public EasyNeedRequestValidator() => RuleFor(x => x.Text).NotEmpty().MaximumLength(300);
}

/// <summary>
/// A relative's needs on the family's shopping list ("Babam bir şey istedi, kim alacak?"): the family hears about what
/// the relative adds on their Kolay mod phone, with "Ben alırım" on the notification; the first one to take it is
/// told to the others and to the relative's phone ("Mert getiriyor"). Nobody taking a "bugün lazım" need within three
/// hours (or any other need by 18:00 the next day) brings one orange reminder.
/// </summary>
public class ElderNeedService(HallyDbContext db, ElderCareService care, NotificationPublisher publisher, ChildDevicePush devicePush,
    IHubContext<ChatHub, IChatClient> hub, TimeProvider clock, ILogger<ElderNeedService> logger)
{
    public static readonly TimeSpan TodayGrace = TimeSpan.FromHours(3);
    public const int EveningHour = 18;

    /// <summary>Adults told about a need: those who look after the person, and for a health item only those allowed to
    /// see health data. Never a child's phone.</summary>
    public Task<List<(Guid Id, string Locale)>> WatchersAsync(Guid familyId, Guid personId, bool health, CancellationToken ct) =>
        health ? care.HealthWatchersAsync(familyId, personId, ct) : care.WatchersAsync(familyId, personId, null, ct);

    /// <summary>The relative added these on their phone: one notification with "Ben alırım" per adult.</summary>
    public async Task AddedAsync(Child person, IReadOnlyList<ShoppingItem> items, CancellationToken ct)
    {
        if (items.Count == 0)
        {
            return;
        }

        var text = string.Join(", ", items.Select(i => i.Text));
        var today = items.Any(i => i.NeededToday);
        var health = items.Any(i => i.Health);
        var first = items[0];
        foreach (var (id, locale) in await WatchersAsync(person.FamilyId, person.Id, health, ct))
        {
            await publisher.AddAsync(id, person.FamilyId, NotificationKind.ElderNeedAdded,
                Texts.Get(locale, "need.added.title", ("person", person.FirstName), ("items", text)),
                Texts.Get(locale, today ? "need.added.body.today" : "need.added.body"),
                null, first.Id, $"need:added:{first.Id:N}:{id:N}", ct);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        await AnnounceAsync(person.FamilyId, ct);
    }

    /// <summary>Someone said "Ben alırım": the others' "kim alacak?" goes quiet and the relative's phone hears who is coming.</summary>
    public async Task TakenAsync(ShoppingItem item, Guid takerId, CancellationToken ct)
    {
        if (item.ForPersonId is not { } personId)
        {
            return;
        }

        var person = await db.Children.AsNoTracking().FirstAsync(c => c.Id == personId, ct);
        var name = FirstName(await db.Users.AsNoTracking().Where(u => u.Id == takerId).Select(u => u.DisplayName).FirstAsync(ct));
        foreach (var (id, locale) in await WatchersAsync(item.FamilyId, personId, item.Health, ct))
        {
            if (id == takerId)
            {
                continue;
            }

            await publisher.AddAsync(id, item.FamilyId, NotificationKind.ElderNeedTaken,
                Texts.Get(locale, "need.taken.title", ("name", name), ("item", item.Text)),
                Texts.Get(locale, "need.taken.body", ("person", person.FirstName)),
                null, item.Id, $"need:taken:{item.Id:N}:{takerId:N}:{id:N}", ct);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        await devicePush.SendAsync(item.FamilyId, personId, lang =>
            (Texts.Get(lang, "need.coming.title", ("name", name)), item.Text), ct, kind: "NeedTaken");
    }

    /// <summary>Every 15 minutes: one orange reminder for each need nobody took in time.</summary>
    public async Task<int> RemindAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var open = await db.ShoppingItems.AsNoTracking()
            .Where(i => i.ForPersonId != null && i.CheckedAt == null && i.TakenByUserId == null && i.CreatedAt < now - TodayGrace)
            .ToListAsync(ct);
        var sent = 0;
        foreach (var family in open.GroupBy(i => i.FamilyId))
        {
            var tz = await db.FamilyTimeZoneAsync(family.Key, ct);
            var local = FamilyTimeZone.ToFamilyTime(now, tz);
            foreach (var item in family)
            {
                var due = item.NeededToday || (local.Hour >= EveningHour && FamilyTimeZone.LocalDate(item.CreatedAt, tz) < DateOnly.FromDateTime(local.DateTime));
                if (!due || now - item.CreatedAt > TimeSpan.FromDays(14))
                {
                    continue;
                }

                var person = await db.Children.AsNoTracking().FirstOrDefaultAsync(c => c.Id == item.ForPersonId, ct);
                if (person is null)
                {
                    continue;
                }

                var hours = (int)Math.Floor((now - item.CreatedAt).TotalHours);
                foreach (var (id, locale) in await WatchersAsync(item.FamilyId, person.Id, item.Health, ct))
                {
                    if (await publisher.AddAsync(id, item.FamilyId, NotificationKind.ElderNeedOpen,
                            Texts.Get(locale, "need.open.title", ("person", person.FirstName), ("item", item.Text)),
                            item.NeededToday ? Texts.Plural(locale, "need.open.body.today", hours) : Texts.Get(locale, "need.open.body"),
                            null, item.Id, $"need:open:{item.Id:N}:{id:N}", ct))
                    {
                        sent++;
                    }
                }
            }
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return sent;
    }

    public async Task AnnounceAsync(Guid familyId, CancellationToken ct)
    {
        try
        {
            var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).Select(m => m.UserId).ToListAsync(ct);
            await hub.Clients.Groups(members.Select(ChatHub.UserGroup).ToList()).ShoppingChanged(new ShoppingEvent(familyId));
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Realtime shopping event failed");
        }
    }

    public static string FirstName(string name) => name.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? name;
}

/// <summary>Kolay mod: "İhtiyacım var". The relative adds what they need (spoken or from big tiles) and sees who is
/// bringing it. Prices and costs never show here.</summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.Policy)]
[Route("api/v1/elder/needs")]
public class EasyNeedsController(HallyDbContext db, ElderNeedService needs, TimeProvider clock) : ControllerBase
{
    public const int MaxOpenPerPerson = 50;

    /// <summary>Open and taken needs, then what was bought in the last three days.</summary>
    [HttpGet]
    public async Task<List<EasyNeedDto>> List(CancellationToken ct) => await LoadAsync(await PersonAsync(ct), ct);

    [HttpPost]
    [ProducesResponseType<List<EasyNeedDto>>(201)]
    public async Task<IActionResult> Add(EasyNeedRequest request, CancellationToken ct)
    {
        var person = await PersonAsync(ct);
        if (request.Health)
        {
            Consents.HealthConsentGuard.Ensure(person);
        }

        var lines = ShoppingController.SplitLines(request.Text);
        if (lines.Count == 0)
        {
            throw new DomainException("shopping.text_invalid", "Nothing to add.");
        }

        var open = await db.ShoppingItems.Where(i => i.ForPersonId == person.Id && i.CheckedAt == null).ToListAsync(ct);
        if (open.Count + lines.Count > MaxOpenPerPerson)
        {
            throw new DomainException("shopping.too_many", $"At most {MaxOpenPerPerson} open needs.");
        }

        var now = clock.GetUtcNow();
        var added = new List<ShoppingItem>();
        foreach (var line in lines)
        {
            var key = ShoppingItem.Normalize(line);
            // Asking again for something already on the list does not add it twice; "bugün lazım" still counts.
            if (open.Concat(added).Any(i => ShoppingItem.Normalize(i.Text) == key))
            {
                continue;
            }

            var item = ShoppingItem.ForPerson(person.FamilyId, person.Id, null, line, null, request.NeededToday, request.Health, now.AddMicroseconds(added.Count));
            db.ShoppingItems.Add(item);
            added.Add(item);
        }

        await db.SaveChangesAsync(ct);
        await needs.AddedAsync(person, added, ct);
        return StatusCode(201, await LoadAsync(person, ct));
    }

    private async Task<List<EasyNeedDto>> LoadAsync(Child person, CancellationToken ct)
    {
        var since = clock.GetUtcNow().AddDays(-3);
        var items = await db.ShoppingItems.AsNoTracking()
            .Where(i => i.ForPersonId == person.Id && (i.CheckedAt == null || i.CheckedAt > since)).ToListAsync(ct);
        var ids = items.SelectMany(i => new[] { i.TakenByUserId, i.CheckedByUserId }).OfType<Guid>().Distinct().ToList();
        var names = await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => ElderNeedService.FirstName(u.DisplayName), ct);
        return items
            .OrderBy(i => i.IsChecked).ThenBy(i => i.TakenByUserId != null).ThenByDescending(i => i.NeededToday).ThenBy(i => i.CreatedAt)
            .Select(i => i.IsChecked
                ? new EasyNeedDto(i.Id, i.Text, i.Quantity, i.NeededToday, i.Health, "Bought", i.CheckedByUserId is { } c ? names.GetValueOrDefault(c) : null, i.CheckedAt!.Value)
                : i.TakenByUserId is { } t
                    ? new EasyNeedDto(i.Id, i.Text, i.Quantity, i.NeededToday, i.Health, "Taken", names.GetValueOrDefault(t), i.TakenAt ?? i.CreatedAt)
                    : new EasyNeedDto(i.Id, i.Text, i.Quantity, i.NeededToday, i.Health, "Open", null, i.CreatedAt))
            .ToList();
    }

    private async Task<Child> PersonAsync(CancellationToken ct)
    {
        var person = await db.Children.AsNoTracking().FirstAsync(c => c.Id == User.ChildId() && c.FamilyId == User.ChildFamilyId(), ct);
        if (!person.IsElder)
        {
            throw new ForbiddenException("elder.only", "Kolay mod is for a relative's phone.");
        }

        return person;
    }
}
