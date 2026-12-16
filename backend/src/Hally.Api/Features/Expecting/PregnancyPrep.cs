using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Expecting;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Expecting;

/// <param name="List"><c>HospitalBag</c>, <c>Nursery</c> or <c>HomeWeek</c>.</param>
/// <param name="Section"><c>Mother</c>, <c>Baby</c> or <c>Partner</c> in the hospital bag, else <c>None</c>.</param>
/// <param name="PerBaby">Needed once per baby: the app shows "×2" for twins.</param>
public record PregnancyPrepItemDto(
    Guid Id,
    string List,
    string Section,
    string Text,
    bool PerBaby,
    Guid? AssigneeUserId,
    string? AssigneeName,
    bool Done,
    string? DoneBy);

/// <param name="Person">Someone an item can be given to.</param>
public record PregnancyPrepPersonDto(Guid UserId, string Name);

/// <param name="Full">False for someone who sees only the countdown: <paramref name="Items"/> are then only theirs.</param>
public record PregnancyPrepDto(int BabyCount, bool Full, IReadOnlyList<PregnancyPrepItemDto> Items, IReadOnlyList<PregnancyPrepPersonDto> People);

public record AddPregnancyPrepItemRequest(string List, string? Section, string Text, bool PerBaby = false);

public record UpdatePregnancyPrepItemRequest(string Text, bool PerBaby = false);

public record PregnancyPrepDoneRequest(bool Done);

public record PregnancyPrepAssignRequest(Guid? UserId);

public class AddPregnancyPrepItemRequestValidator : AbstractValidator<AddPregnancyPrepItemRequest>
{
    public AddPregnancyPrepItemRequestValidator()
    {
        RuleFor(x => x.Text).NotEmpty().MaximumLength(PregnancyPrepItem.MaxText);
        RuleFor(x => x.List).Must(l => Enum.TryParse<PregnancyPrepList>(l, true, out _));
        RuleFor(x => x.Section).Must(s => s is null || Enum.TryParse<PregnancyPrepSection>(s, true, out _));
    }
}

public class UpdatePregnancyPrepItemRequestValidator : AbstractValidator<UpdatePregnancyPrepItemRequest>
{
    public UpdatePregnancyPrepItemRequestValidator() => RuleFor(x => x.Text).NotEmpty().MaximumLength(PregnancyPrepItem.MaxText);
}

/// <summary>
/// "Hazırlık": the hospital bag, the nursery and the first week at home. The pregnant person and those who see
/// everything shape the lists and give items to people; someone who sees only the countdown (an "Aile üyesi", a
/// caregiver) sees and ticks just the items given to them, so the rest of the pregnancy stays private. Everyone else
/// gets 404.
/// </summary>
public class PregnancyPrepService(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock)
{
    /// <summary>The suggestions, by list and section. In the texts a leading "*" marks an item needed once per baby.</summary>
    private static readonly (PregnancyPrepList List, PregnancyPrepSection Section, string Key)[] Suggestions =
    [
        (PregnancyPrepList.HospitalBag, PregnancyPrepSection.Mother, "pregnancy.prep.bag.mother"),
        (PregnancyPrepList.HospitalBag, PregnancyPrepSection.Baby, "pregnancy.prep.bag.baby"),
        (PregnancyPrepList.HospitalBag, PregnancyPrepSection.Partner, "pregnancy.prep.bag.partner"),
        (PregnancyPrepList.Nursery, PregnancyPrepSection.None, "pregnancy.prep.nursery"),
        (PregnancyPrepList.HomeWeek, PregnancyPrepSection.None, "pregnancy.prep.home"),
    ];

    public async Task<PregnancyPrepDto> GetAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await FindAsync(familyId, id, userId, ct);
        if (p.ViewOf(userId) == PregnancyView.Full && !p.PrepSeeded && p.ClosedAt is null)
        {
            await SeedAsync(p, userId, ct);
        }

        return await DtoAsync(p, userId, ct);
    }

    public async Task<PregnancyPrepDto> AddAsync(Guid familyId, Guid id, AddPregnancyPrepItemRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        var list = Enum.Parse<PregnancyPrepList>(request.List, true);
        var section = request.Section is { } s ? Enum.Parse<PregnancyPrepSection>(s, true) : PregnancyPrepSection.None;
        var positions = await db.PregnancyPrepItems.Where(i => i.PregnancyId == id && i.List == list).Select(i => i.Position).ToListAsync(ct);
        if (positions.Count >= PregnancyPrepItem.MaxPerList)
        {
            throw new DomainException("prep.items_invalid", $"A list holds at most {PregnancyPrepItem.MaxPerList} items.");
        }

        db.PregnancyPrepItems.Add(new PregnancyPrepItem(familyId, id, list, section, request.Text, request.PerBaby,
            positions.Count == 0 ? 0 : positions.Max() + 1, clock.GetUtcNow()));
        await db.SaveChangesAsync(ct);
        return await DtoAsync(p, userId, ct);
    }

    public async Task<PregnancyPrepDto> UpdateAsync(Guid familyId, Guid id, Guid itemId, UpdatePregnancyPrepItemRequest request, Guid userId,
        CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        var item = await FindItemAsync(id, itemId, ct);
        item.Rename(request.Text, request.PerBaby);
        await db.SaveChangesAsync(ct);
        return await DtoAsync(p, userId, ct);
    }

    public async Task<PregnancyPrepDto> DeleteAsync(Guid familyId, Guid id, Guid itemId, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        db.PregnancyPrepItems.Remove(await FindItemAsync(id, itemId, ct));
        await db.SaveChangesAsync(ct);
        return await DtoAsync(p, userId, ct);
    }

    /// <summary>Ticks an item: those who see everything tick any item, a countdown viewer only their own.</summary>
    public async Task<PregnancyPrepDto> CheckAsync(Guid familyId, Guid id, Guid itemId, bool done, Guid userId, CancellationToken ct)
    {
        var p = await FindAsync(familyId, id, userId, ct);
        EnsureOpen(p);
        var item = await FindItemAsync(id, itemId, ct);
        if (p.ViewOf(userId) != PregnancyView.Full && item.AssigneeUserId != userId)
        {
            throw new NotFoundException("prep.not_found", "Not found.");
        }

        item.Check(done, userId, clock.GetUtcNow());
        await db.SaveChangesAsync(ct);
        return await DtoAsync(p, userId, ct);
    }

    /// <summary>"Mert'e ver": gives the item to someone who sees the pregnancy (or to nobody); they hear about it.</summary>
    public async Task<PregnancyPrepDto> AssignAsync(Guid familyId, Guid id, Guid itemId, Guid? assignee, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        var item = await FindItemAsync(id, itemId, ct);
        if (assignee is { } a && p.ViewOf(a) is null)
        {
            throw new DomainException("prep.assignee_invalid", "Only someone who sees the pregnancy can take this.");
        }

        var changed = item.AssigneeUserId != assignee;
        item.Assign(assignee);
        if (changed && assignee is { } to && to != userId)
        {
            var by = await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => u.DisplayName).FirstAsync(ct);
            var locale = await db.Users.AsNoTracking().Where(u => u.Id == to).Select(u => u.Locale).FirstAsync(ct);
            await publisher.AddAsync(to, familyId, NotificationKind.PregnancyPrep,
                Texts.Get(locale, "pregnancy.prep.assigned.title", ("by", by)), item.Text, null, p.Id,
                $"pregnancy.prep:{item.Id:N}:{to:N}:{clock.GetUtcNow():yyyyMMddHHmm}", ct);
        }

        await db.SaveChangesAsync(ct);
        if (changed)
        {
            await publisher.FlushPushAsync(ct);
        }

        return await DtoAsync(p, userId, ct);
    }

    /// <summary>Fills the lists once with Hally's suggestions, in the language of whoever opens them first.</summary>
    private async Task SeedAsync(Pregnancy p, Guid userId, CancellationToken ct)
    {
        var tracked = await db.Pregnancies.FirstAsync(x => x.Id == p.Id, ct);
        tracked.MarkPrepSeeded();
        p.MarkPrepSeeded();
        var locale = await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => u.Locale).FirstOrDefaultAsync(ct);
        var now = clock.GetUtcNow();
        var positions = new Dictionary<PregnancyPrepList, int>();
        foreach (var (list, section, key) in Suggestions)
        {
            foreach (var raw in Texts.Get(locale, key).Split('|', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            {
                var perBaby = raw.StartsWith('*');
                var position = positions.GetValueOrDefault(list);
                positions[list] = position + 1;
                db.PregnancyPrepItems.Add(new PregnancyPrepItem(p.FamilyId, p.Id, list, section, perBaby ? raw[1..] : raw, perBaby, position,
                    now.AddMicroseconds(position)));
            }
        }

        await db.SaveChangesAsync(ct);
    }

    private async Task<PregnancyPrepDto> DtoAsync(Pregnancy p, Guid userId, CancellationToken ct)
    {
        var full = p.ViewOf(userId) == PregnancyView.Full;
        var query = db.PregnancyPrepItems.AsNoTracking().Where(i => i.PregnancyId == p.Id);
        if (!full)
        {
            query = query.Where(i => i.AssigneeUserId == userId);
        }

        var items = await query.OrderBy(i => i.List).ThenBy(i => i.Position).ToListAsync(ct);

        // Whoever no longer sees the pregnancy keeps no items.
        var people = new List<Guid> { p.CarrierUserId };
        people.AddRange(p.FullViewers);
        people.AddRange(p.CountdownViewers);
        var userIds = people.Concat(items.Where(i => i.DoneByUserId != null).Select(i => i.DoneByUserId!.Value)).Distinct().ToList();
        var names = await db.Users.AsNoTracking().Where(u => userIds.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        string? Name(Guid? id) => id is { } x ? names.GetValueOrDefault(x) : null;

        var dtos = items.Select(i =>
        {
            var assignee = i.AssigneeUserId is { } a && p.ViewOf(a) is not null ? a : (Guid?)null;
            return new PregnancyPrepItemDto(i.Id, i.List.ToString(), i.Section.ToString(), i.Text, i.PerBaby, assignee, Name(assignee), i.Done,
                Name(i.DoneByUserId));
        }).ToList();
        var assignable = full
            ? people.Distinct().Where(names.ContainsKey).Select(id => new PregnancyPrepPersonDto(id, names[id])).ToList()
            : [];
        return new PregnancyPrepDto(p.BabyCount, full, dtos, assignable);
    }

    private static void EnsureOpen(Pregnancy p)
    {
        // The first week at home comes after the birth, so a born pregnancy's lists stay in use; a closed one is archived.
        if (p.ClosedAt is not null)
        {
            throw new DomainException("pregnancy.closed", "This pregnancy is archived.");
        }
    }

    /// <summary>Anyone who sees the pregnancy (fully or the countdown).</summary>
    private async Task<Pregnancy> FindAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await db.Pregnancies.AsNoTracking().FirstOrDefaultAsync(x => x.Id == id && x.FamilyId == familyId, ct);
        return p?.ViewOf(userId) is not null ? p : throw new NotFoundException("pregnancy.not_found", "Not found.");
    }

    private async Task<Pregnancy> FindFullAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await FindAsync(familyId, id, userId, ct);
        if (p.ViewOf(userId) != PregnancyView.Full)
        {
            throw new NotFoundException("pregnancy.not_found", "Not found.");
        }

        EnsureOpen(p);
        return p;
    }

    private async Task<PregnancyPrepItem> FindItemAsync(Guid pregnancyId, Guid itemId, CancellationToken ct) =>
        await db.PregnancyPrepItems.FirstOrDefaultAsync(i => i.Id == itemId && i.PregnancyId == pregnancyId, ct)
        ?? throw new NotFoundException("prep.not_found", "Not found.");
}

/// <summary>Everyone who sees the pregnancy may read; the endpoints themselves narrow it down.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/pregnancies/{id:guid}/prep")]
public class PregnancyPrepController(PregnancyPrepService prep) : ControllerBase
{
    [CaregiverAllowed]
    [HttpGet]
    public Task<PregnancyPrepDto> Get(Guid familyId, Guid id, CancellationToken ct) => prep.GetAsync(familyId, id, User.UserId(), ct);

    [HttpPost("items")]
    [Idempotent]
    public Task<PregnancyPrepDto> Add(Guid familyId, Guid id, AddPregnancyPrepItemRequest request, CancellationToken ct) =>
        prep.AddAsync(familyId, id, request, User.UserId(), ct);

    [HttpPut("items/{itemId:guid}")]
    public Task<PregnancyPrepDto> Update(Guid familyId, Guid id, Guid itemId, UpdatePregnancyPrepItemRequest request, CancellationToken ct) =>
        prep.UpdateAsync(familyId, id, itemId, request, User.UserId(), ct);

    [HttpDelete("items/{itemId:guid}")]
    public Task<PregnancyPrepDto> Delete(Guid familyId, Guid id, Guid itemId, CancellationToken ct) =>
        prep.DeleteAsync(familyId, id, itemId, User.UserId(), ct);

    [CaregiverAllowed]
    [HttpPut("items/{itemId:guid}/done")]
    public Task<PregnancyPrepDto> Check(Guid familyId, Guid id, Guid itemId, PregnancyPrepDoneRequest request, CancellationToken ct) =>
        prep.CheckAsync(familyId, id, itemId, request.Done, User.UserId(), ct);

    [HttpPut("items/{itemId:guid}/assignee")]
    public Task<PregnancyPrepDto> Assign(Guid familyId, Guid id, Guid itemId, PregnancyPrepAssignRequest request, CancellationToken ct) =>
        prep.AssignAsync(familyId, id, itemId, request.UserId, User.UserId(), ct);
}
