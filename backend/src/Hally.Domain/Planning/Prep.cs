using Hally.Domain.Common;

namespace Hally.Domain.Planning;

/// <summary>
/// A reusable packing list ("Yüzme çantası", "Tatil bavulu"). It attaches itself to events whose title contains
/// <see cref="Keyword"/>, or to events picked by hand (<see cref="EventIds"/>); each occurrence then gets its own
/// <see cref="PrepList"/>, so a weekly lesson starts from scratch every week.
/// </summary>
public class PrepTemplate : Entity
{
    public const int MaxTitle = 60;
    public const int MaxEmoji = 16;
    public const int MaxKeyword = 40;
    public const int MaxItems = 40;
    public const int MaxItemLength = 80;
    public const int MaxPerFamily = 50;
    public const int MaxEvents = 20;

    /// <summary>"Bir akşam önce 20:00", the default reminder.</summary>
    public static readonly TimeOnly DefaultReminder = new(20, 0);

    private PrepTemplate() { }

    public PrepTemplate(Guid familyId, DateTimeOffset now)
    {
        FamilyId = familyId;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public string Title { get; private set; } = default!;
    public string Emoji { get; private set; } = "📝";
    public List<string> Items { get; private set; } = [];

    /// <summary>Events whose title contains this word get the list (case and Turkish dotted I ignored).</summary>
    public string? Keyword { get; private set; }

    /// <summary>Events the list was attached to by hand ("Hazırlık ekle").</summary>
    public List<Guid> EventIds { get; private set; } = [];

    /// <summary>Evening-before reminder time; null means no reminder.</summary>
    public TimeOnly? ReminderTime { get; private set; } = DefaultReminder;

    /// <summary>Show the list on the child's own phone so they can tick it themselves.</summary>
    public bool ChildPhone { get; private set; } = true;

    /// <summary>Deleted templates are kept hidden so the built-in ones never come back.</summary>
    public bool Archived { get; private set; }

    public void Update(string title, string? emoji, IEnumerable<string>? items, string? keyword, TimeOnly? reminderTime, bool childPhone)
    {
        title = (title ?? "").Trim();
        if (title.Length is 0 or > MaxTitle)
        {
            throw new DomainException("prep.title_invalid", $"Title must be 1-{MaxTitle} characters.");
        }

        emoji = string.IsNullOrWhiteSpace(emoji) ? "📝" : emoji.Trim();
        if (emoji.Length > MaxEmoji)
        {
            throw new DomainException("prep.emoji_invalid", "Emoji is too long.");
        }

        keyword = string.IsNullOrWhiteSpace(keyword) ? null : keyword.Trim();
        if (keyword is { Length: > MaxKeyword })
        {
            throw new DomainException("prep.keyword_invalid", $"Keyword must be at most {MaxKeyword} characters.");
        }

        Title = title;
        Emoji = emoji;
        Items = CheckItems(items);
        Keyword = keyword;
        ReminderTime = reminderTime;
        ChildPhone = childPhone;
    }

    public void Attach(Guid eventId)
    {
        if (EventIds.Contains(eventId))
        {
            return;
        }

        if (EventIds.Count >= MaxEvents)
        {
            throw new DomainException("prep.too_many_events", $"A list can be attached to at most {MaxEvents} events.");
        }

        EventIds = [.. EventIds, eventId];
    }

    public void Detach(Guid eventId) => EventIds = EventIds.Where(e => e != eventId).ToList();

    public void Archive() => Archived = true;

    public bool Matches(Guid eventId, string eventTitle) =>
        EventIds.Contains(eventId) || (Keyword is { } k && Fold(eventTitle).Contains(Fold(k), StringComparison.Ordinal));

    public static List<string> CheckItems(IEnumerable<string>? items)
    {
        var list = (items ?? []).Select(i => (i ?? "").Trim()).Where(i => i.Length > 0).Distinct().ToList();
        if (list.Count > MaxItems || list.Any(i => i.Length > MaxItemLength))
        {
            throw new DomainException("prep.items_invalid", $"At most {MaxItems} items of {MaxItemLength} characters.");
        }

        return list;
    }

    /// <summary>Lower case that treats I, İ and ı alike, so "YÜZME", "Yüzme" and "yüzme" all match.</summary>
    public static string Fold(string s) =>
        s.Replace('İ', 'i').Replace('I', 'i').Replace('ı', 'i').ToLowerInvariant();
}

/// <summary>
/// One packing list for one day: made from a template for an event occurrence, or by hand ("Tatil bavulu" for
/// Friday). Parents, caregivers and (when <see cref="ChildPhone"/>) the child tick the items.
/// </summary>
public class PrepList : Entity
{
    private PrepList() { }

    public PrepList(Guid familyId, PrepTemplate template, DateOnly day, Guid? eventId, IEnumerable<Guid> childIds, DateTimeOffset now)
    {
        FamilyId = familyId;
        TemplateId = template.Id;
        Title = template.Title;
        Emoji = template.Emoji;
        Day = day;
        EventId = eventId;
        ChildIds = childIds.Distinct().ToList();
        ReminderTime = template.ReminderTime;
        ChildPhone = template.ChildPhone;
        CreatedAt = now;
        Items = template.Items.Select((text, i) => new PrepItem(Id, i, text)).ToList();
    }

    public Guid FamilyId { get; private set; }
    public Guid? TemplateId { get; private set; }
    public string Title { get; private set; } = default!;
    public string Emoji { get; private set; } = "📝";

    /// <summary>The family-local day the list is for (the event's day).</summary>
    public DateOnly Day { get; private set; }

    public Guid? EventId { get; private set; }
    public List<Guid> ChildIds { get; private set; } = [];
    public TimeOnly? ReminderTime { get; private set; }
    public bool ChildPhone { get; private set; }

    /// <summary>Removed by a parent: an event list stays dismissed instead of being made again.</summary>
    public bool Dismissed { get; private set; }

    public DateTimeOffset? CompletedAt { get; private set; }
    public List<PrepItem> Items { get; private set; } = [];

    public bool Complete => Items.Count > 0 && Items.All(i => i.Done);

    public PrepItem AddItem(string text)
    {
        text = (text ?? "").Trim();
        if (text.Length is 0 or > PrepTemplate.MaxItemLength || Items.Count >= PrepTemplate.MaxItems)
        {
            throw new DomainException("prep.items_invalid", $"At most {PrepTemplate.MaxItems} items of {PrepTemplate.MaxItemLength} characters.");
        }

        var item = new PrepItem(Id, Items.Count == 0 ? 0 : Items.Max(i => i.Position) + 1, text);
        Items.Add(item);
        CompletedAt = null;
        return item;
    }

    /// <summary>Ticks or unticks an item. Returns true when this tick completed the list.</summary>
    public bool Check(Guid itemId, bool done, Guid? userId, Guid? childId, DateTimeOffset now)
    {
        var item = Items.FirstOrDefault(i => i.Id == itemId) ?? throw new DomainException("prep.item_not_found", "Item not found.");
        var wasComplete = CompletedAt is not null;
        item.Set(done, userId, childId, now);
        CompletedAt = Complete ? CompletedAt ?? now : null;
        return !wasComplete && CompletedAt is not null;
    }

    public void Dismiss() => Dismissed = true;
}

public class PrepItem : Entity
{
    private PrepItem() { }

    public PrepItem(Guid listId, int position, string text)
    {
        ListId = listId;
        Position = position;
        Text = text;
    }

    public Guid ListId { get; private set; }
    public int Position { get; private set; }
    public string Text { get; private set; } = default!;
    public bool Done { get; private set; }

    /// <summary>The adult who ticked it.</summary>
    public Guid? DoneByUserId { get; private set; }

    /// <summary>The child who ticked it on their own phone.</summary>
    public Guid? DoneByChildId { get; private set; }

    public DateTimeOffset? DoneAt { get; private set; }

    public void Set(bool done, Guid? userId, Guid? childId, DateTimeOffset now)
    {
        Done = done;
        DoneByUserId = done ? userId : null;
        DoneByChildId = done ? childId : null;
        DoneAt = done ? now : null;
    }
}
