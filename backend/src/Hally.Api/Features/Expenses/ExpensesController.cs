using System.Globalization;
using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Messages;
using Hally.Domain.Common;
using Hally.Domain.Expenses;
using Hally.Domain.Families;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Expenses;

/// <param name="PersonId">Set for a relative's care cost ("Babam").</param>
/// <param name="RepeatMonthly">The first of a monthly series; <paramref name="RepeatOfId"/> marks a month's copy.</param>
/// <param name="SharedWith">Who splits it, with <paramref name="Shares"/> in the same order.</param>
public record ExpenseDto(Guid Id, string Title, decimal Amount, string Category, DateOnly Date, Guid PaidByUserId, string? PaidByName, Guid? ChildId,
    string? Note, decimal MyShare, Guid? PersonId = null, bool RepeatMonthly = false, Guid? RepeatOfId = null,
    IReadOnlyList<Guid>? SharedWith = null, IReadOnlyList<decimal>? Shares = null);

public record SettlementDto(Guid Id, Guid FromUserId, string? FromName, Guid ToUserId, string? ToName, decimal Amount, DateOnly Date, Guid? PersonId = null);

public record CategoryTotalDto(string Category, decimal Amount);

/// <param name="Net">Positive: the others owe this adult; negative: this adult owes.</param>
public record ExpenseBalanceDto(Guid UserId, string Name, decimal Net);

/// <summary>Who should pay whom to even out.</summary>
public record SettleSuggestionDto(Guid FromUserId, string FromName, Guid ToUserId, string ToName, decimal Amount);

/// <param name="Person">The filter this answers: "all", "home" (household and children) or a relative's id.</param>
/// <param name="Balances">All-time within the filter, not just this month.</param>
/// <param name="Suggestions">Every payment needed to even out (the biggest debtor pays the biggest creditor first);
/// <paramref name="Suggestion"/> is the first.</param>
public record ExpenseMonthDto(string Month, string Currency, decimal Total, IReadOnlyList<CategoryTotalDto> ByCategory, IReadOnlyList<ExpenseDto> Expenses,
    IReadOnlyList<SettlementDto> Settlements, IReadOnlyList<ExpenseBalanceDto> Balances, SettleSuggestionDto? Suggestion,
    string Person = "all", IReadOnlyList<SettleSuggestionDto>? Suggestions = null);

/// <param name="ChildId">A child, or a relative for a care cost.</param>
/// <param name="SharedWith">Who splits it; null takes the relative's cost settings (or every adult).</param>
/// <param name="Weights">Percentages in the order of <paramref name="SharedWith"/>; null splits equally.</param>
/// <param name="RepeatMonthly">"Her ay tekrarla": added again on the same day every month.</param>
/// <param name="ShoppingItemId">The bought shopping item this is for ("Aldım → masrafa ekle").</param>
public record AddExpenseRequest(string Title, decimal Amount, ExpenseCategory Category = ExpenseCategory.Other, DateOnly? Date = null,
    Guid? PaidByUserId = null, Guid? ChildId = null, string? Note = null, IReadOnlyList<Guid>? SharedWith = null, IReadOnlyList<int>? Weights = null,
    bool RepeatMonthly = false, Guid? ShoppingItemId = null);

/// <summary>I paid <see cref="ToUserId"/> this much (for a relative's costs when <see cref="PersonId"/> is set).</summary>
public record SettleRequest(Guid ToUserId, decimal Amount, Guid? PersonId = null);

public record RepeatRequest(bool RepeatMonthly);

/// <summary>Live note that expenses changed; apps reload.</summary>
public record ExpensesEvent(Guid FamilyId);

/// <param name="Paid">What this adult paid this month.</param>
/// <param name="Share">Their part of this month's costs.</param>
public record PersonCostDto(Guid UserId, string Name, decimal Paid, decimal Share);

public record MonthTotalDto(string Month, decimal Total);

/// <summary>"Babam · Aralık özeti": the month's total, categories, who paid what against their share, the payments that
/// even out this month, and the last six months.</summary>
public record CostSummaryDto(string Month, string Person, string Currency, decimal Total, decimal PreviousTotal, IReadOnlyList<CategoryTotalDto> ByCategory,
    IReadOnlyList<PersonCostDto> People, IReadOnlyList<SettleSuggestionDto> Transfers, IReadOnlyList<MonthTotalDto> LastMonths);

/// <param name="Sharers">Adults who split the relative's costs.</param>
/// <param name="Weights">Percent per sharer, or null for equal.</param>
/// <param name="Viewers">Adults who only see them.</param>
/// <param name="Adults">Every adult of the family to pick from.</param>
public record CareCostSettingsDto(Guid PersonId, IReadOnlyList<Guid> Sharers, IReadOnlyList<int>? Weights, IReadOnlyList<Guid> Viewers,
    IReadOnlyList<ExpenseBalanceDto> Adults);

public record CareCostSettingsRequest(IReadOnlyList<Guid> Sharers, IReadOnlyList<int>? Weights = null, IReadOnlyList<Guid>? Viewers = null);

public class AddExpenseRequestValidator : AbstractValidator<AddExpenseRequest>
{
    public AddExpenseRequestValidator()
    {
        RuleFor(x => x.Title).NotEmpty().MaximumLength(80);
        RuleFor(x => x.Amount).GreaterThan(0).LessThanOrEqualTo(Expense.MaxAmount);
        RuleFor(x => x.Note).MaximumLength(200);
    }
}

/// <summary>
/// What an adult may see of a family's costs. Household and children's costs are for every adult; a relative's care costs
/// only for the adults who share them, the payer and the viewers set in <see cref="CareCostSettings"/>
/// ("Babam'ın masraflarını kimler paylaşır?"). Without settings every adult shares and sees them.
/// </summary>
public class CostAccess(HallyDbContext db)
{
    public sealed record View(Guid Me, IReadOnlyList<(Guid Id, string Name)> Adults, IReadOnlySet<Guid> Elders, IReadOnlyDictionary<Guid, CareCostSettings> Settings)
    {
        public bool IsElder(Guid? personId) => personId is { } p && Elders.Contains(p);

        public bool SeesPerson(Guid personId) => !Settings.TryGetValue(personId, out var s) || s.Sees(Me);

        public bool Sees(Expense e) => !IsElder(e.ChildId) || e.PaidByUserId == Me || e.SharedWith.Contains(Me) || SeesPerson(e.ChildId!.Value);

        public bool Sees(Settlement s) => s.PersonId is not { } p || s.FromUserId == Me || s.ToUserId == Me || SeesPerson(p);

        /// <summary>Default split of a relative's costs: the settings' sharers, or every adult equally.</summary>
        public (List<Guid> Sharers, List<int>? Weights) SplitFor(Guid? personId) =>
            IsElder(personId) && Settings.TryGetValue(personId!.Value, out var s) ? (s.SharerIds.ToList(), s.Weights?.ToList()) : (Adults.Select(a => a.Id).ToList(), null);
    }

    public async Task<View> LoadAsync(Guid familyId, Guid me, CancellationToken ct)
    {
        var adults = await db.FamilyMembers.AsNoTracking().Where(f => f.FamilyId == familyId && f.Role != FamilyRole.Caregiver)
            .Join(db.Users.AsNoTracking(), f => f.UserId, u => u.Id, (f, u) => new { u.Id, u.DisplayName, f.CreatedAt }).OrderBy(a => a.CreatedAt).ToListAsync(ct);
        var elders = await db.Children.AsNoTracking().Where(c => c.FamilyId == familyId && c.Kind == CareKind.Elder).Select(c => c.Id).ToListAsync(ct);
        var settings = await db.CareCostSettings.AsNoTracking().Where(s => s.FamilyId == familyId).ToDictionaryAsync(s => s.PersonId, ct);
        return new View(me, adults.Select(a => (a.Id, a.DisplayName)).ToList(), elders.ToHashSet(), settings);
    }

    /// <summary>Evens out nets: the biggest debtor pays the biggest creditor, again and again.</summary>
    public static List<SettleSuggestionDto> Transfers(IEnumerable<(Guid Id, string Name, decimal Net)> nets)
    {
        var debtors = nets.Where(n => n.Net < 0).Select(n => (n.Id, n.Name, Left: -n.Net)).OrderByDescending(n => n.Left).ToList();
        var creditors = nets.Where(n => n.Net > 0).Select(n => (n.Id, n.Name, Left: n.Net)).OrderByDescending(n => n.Left).ToList();
        var result = new List<SettleSuggestionDto>();
        int d = 0, c = 0;
        while (d < debtors.Count && c < creditors.Count)
        {
            var amount = Math.Min(debtors[d].Left, creditors[c].Left);
            if (amount >= 0.01m)
            {
                result.Add(new SettleSuggestionDto(debtors[d].Id, debtors[d].Name, creditors[c].Id, creditors[c].Name, amount));
            }

            debtors[d] = debtors[d] with { Left = debtors[d].Left - amount };
            creditors[c] = creditors[c] with { Left = creditors[c].Left - amount };
            if (debtors[d].Left < 0.01m)
            {
                d++;
            }

            if (creditors[c].Left < 0.01m)
            {
                c++;
            }
        }

        return result;
    }
}

/// <summary>
/// Shared costs between the family's adults: who paid what, each one's share, the running balance and settling up. Costs
/// can be for the household/children or for a relative ("Babam'ın bakım masrafları": carer, medicines, supplies), shared
/// between the siblings chosen for that relative. Hally moves no money; it only keeps the record. Live on
/// <c>/hubs/chat</c> (<c>ExpensesChanged</c>). Never for caregivers, relatives ("Aile üyesi"), children or Kolay mod.
/// </summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/expenses")]
public class ExpensesController(HallyDbContext db, CostAccess costs, IHubContext<ChatHub, IChatClient> hub, TimeProvider clock, ILogger<ExpensesController> logger) : ControllerBase
{
    public const string Currency = "TRY";

    /// <summary>One month (<c>yyyy-MM</c>, default this month) of expenses and settlements, plus all-time balances.</summary>
    /// <param name="person">"all" (default), "home" (household and children) or a relative's id.</param>
    [HttpGet]
    public async Task<ExpenseMonthDto> Month(Guid familyId, [FromQuery] string? month, [FromQuery] string? person, CancellationToken ct)
    {
        var today = await Today(familyId, ct);
        var first = ParseMonth(month, today);
        var next = first.AddMonths(1);
        var me = User.UserId();
        var view = await costs.LoadAsync(familyId, me, ct);
        var (filter, personId) = ParsePerson(person, view);

        var all = (await db.Expenses.AsNoTracking().Where(e => e.FamilyId == familyId).ToListAsync(ct))
            .Where(view.Sees).Where(e => InScope(view, filter, personId, e.ChildId)).ToList();
        var settlements = (await db.Settlements.AsNoTracking().Where(s => s.FamilyId == familyId).ToListAsync(ct))
            .Where(view.Sees).Where(s => filter == "all" || (filter == "home" ? s.PersonId is null : s.PersonId == personId)).ToList();
        var names = await NamesAsync(view, all, settlements, ct);

        var inMonth = all.Where(e => e.Date >= first && e.Date < next).OrderByDescending(e => e.Date).ThenByDescending(e => e.CreatedAt).ToList();
        var net = Settlement.Balances(all, settlements);
        var people = personId is { } pid && view.Settings.TryGetValue(pid, out var set)
            ? set.SharerIds.Select(id => (Id: id, Name: names.GetValueOrDefault(id, ""))).Where(a => a.Name.Length > 0).ToList()
            : view.Adults.ToList();
        foreach (var extra in net.Keys.Where(k => net[k] != 0 && people.All(p => p.Id != k) && names.ContainsKey(k)))
        {
            people.Add((extra, names[extra]));
        }

        var balances = people.Select(a => new ExpenseBalanceDto(a.Id, a.Name, net.GetValueOrDefault(a.Id))).ToList();
        var transfers = CostAccess.Transfers(balances.Select(b => (b.UserId, b.Name, b.Net)));

        return new ExpenseMonthDto(
            first.ToString("yyyy-MM", CultureInfo.InvariantCulture),
            Currency,
            inMonth.Sum(e => e.Amount),
            inMonth.GroupBy(e => e.Category).Select(g => new CategoryTotalDto(g.Key.ToString(), g.Sum(e => e.Amount))).OrderByDescending(c => c.Amount).ToList(),
            inMonth.Select(e => ToDto(e, view, names, me)).ToList(),
            settlements.Where(s => s.Date >= first && s.Date < next).OrderByDescending(s => s.Date)
                .Select(s => new SettlementDto(s.Id, s.FromUserId, names.GetValueOrDefault(s.FromUserId), s.ToUserId, names.GetValueOrDefault(s.ToUserId), s.Amount, s.Date, s.PersonId))
                .ToList(),
            balances,
            transfers.FirstOrDefault(),
            filter == "person" ? personId!.Value.ToString() : filter,
            transfers);
    }

    /// <summary>A month's summary for one filter ("Babam · Aralık özeti"), for the summary page and its PDF.</summary>
    [HttpGet("summary")]
    public async Task<CostSummaryDto> Summary(Guid familyId, [FromQuery] string? month, [FromQuery] string? person, CancellationToken ct)
    {
        var today = await Today(familyId, ct);
        var first = ParseMonth(month, today);
        var next = first.AddMonths(1);
        var me = User.UserId();
        var view = await costs.LoadAsync(familyId, me, ct);
        var (filter, personId) = ParsePerson(person, view);
        var from = first.AddMonths(-5);
        var all = (await db.Expenses.AsNoTracking().Where(e => e.FamilyId == familyId && e.Date >= from && e.Date < next).ToListAsync(ct))
            .Where(view.Sees).Where(e => InScope(view, filter, personId, e.ChildId)).ToList();
        var names = await NamesAsync(view, all, [], ct);
        var inMonth = all.Where(e => e.Date >= first).ToList();
        var prevFirst = first.AddMonths(-1);
        var ids = inMonth.SelectMany(e => e.SharedWith.Append(e.PaidByUserId)).Distinct().ToList();
        var people = ids.Select(id => new PersonCostDto(id, names.GetValueOrDefault(id, ""), inMonth.Where(e => e.PaidByUserId == id).Sum(e => e.Amount),
                inMonth.Sum(e => e.ShareOf(id))))
            .OrderByDescending(p => p.Paid).ToList();
        var transfers = CostAccess.Transfers(people.Select(p => (p.UserId, p.Name, p.Paid - p.Share)));
        var months = Enumerable.Range(0, 6).Select(i => first.AddMonths(i - 5))
            .Select(m => new MonthTotalDto(m.ToString("yyyy-MM", CultureInfo.InvariantCulture), all.Where(e => e.Date >= m && e.Date < m.AddMonths(1)).Sum(e => e.Amount)))
            .ToList();
        return new CostSummaryDto(first.ToString("yyyy-MM", CultureInfo.InvariantCulture), filter == "person" ? personId!.Value.ToString() : filter, Currency,
            inMonth.Sum(e => e.Amount), all.Where(e => e.Date >= prevFirst && e.Date < first).Sum(e => e.Amount),
            inMonth.GroupBy(e => e.Category).Select(g => new CategoryTotalDto(g.Key.ToString(), g.Sum(e => e.Amount))).OrderByDescending(c => c.Amount).ToList(),
            people, transfers, months);
    }

    [HttpPost]
    [ProducesResponseType<ExpenseMonthDto>(201)]
    public async Task<IActionResult> Add(Guid familyId, AddExpenseRequest request, CancellationToken ct)
    {
        var me = User.UserId();
        var view = await costs.LoadAsync(familyId, me, ct);
        var adults = view.Adults.Select(a => a.Id).ToHashSet();
        var payer = request.PaidByUserId ?? me;
        if (!adults.Contains(payer))
        {
            throw new DomainException("expense.payer_not_member", "Pick an adult of this family.");
        }

        if (request.ChildId is { } c && !await db.Children.AnyAsync(x => x.FamilyId == familyId && x.Id == c, ct))
        {
            throw new NotFoundException("child.not_found", "Child not found.");
        }

        if (request.ChildId is { } p && view.IsElder(p) && !view.SeesPerson(p))
        {
            throw new ForbiddenException("expense.person_hidden", "Only the adults sharing this person's costs can add them.");
        }

        var (sharers, weights) = request.SharedWith is { Count: > 0 } chosen ? (chosen.Distinct().ToList(), request.Weights?.ToList()) : view.SplitFor(request.ChildId);
        if (sharers.Any(s => !adults.Contains(s)))
        {
            throw new DomainException("expense.share_invalid", "Pick adults of this family.");
        }

        // A household cost always includes whoever paid (the old rule); a relative's cost can be paid by someone outside the split.
        if (!view.IsElder(request.ChildId) && !sharers.Contains(payer))
        {
            throw new DomainException("expense.share_invalid", "The payer must be one of the adults sharing it.");
        }

        var today = await Today(familyId, ct);
        var date = request.Date ?? today;
        if (date > today || date < today.AddYears(-1))
        {
            throw new DomainException("expense.date_invalid", "Date must be within the last year and not in the future.");
        }

        var expense = new Expense(familyId, request.Title, request.Amount, request.Category, date, payer, sharers, request.ChildId, request.Note,
            me, clock.GetUtcNow(), weights, request.RepeatMonthly);
        db.Expenses.Add(expense);
        if (request.ShoppingItemId is { } itemId)
        {
            var item = await db.ShoppingItems.FirstOrDefaultAsync(i => i.FamilyId == familyId && i.Id == itemId, ct)
                       ?? throw new NotFoundException("shopping.not_found", "Item not found.");
            item.LinkExpense(expense.Id);
        }

        await db.SaveChangesAsync(ct);
        await Announce(familyId, ct);
        return StatusCode(201, await Month(familyId, date.ToString("yyyy-MM", CultureInfo.InvariantCulture), null, ct));
    }

    [HttpDelete("{expenseId:guid}")]
    public async Task<ExpenseMonthDto> Delete(Guid familyId, Guid expenseId, CancellationToken ct)
    {
        var expense = await FindAsync(familyId, expenseId, ct);
        db.Expenses.Remove(expense);
        await db.SaveChangesAsync(ct);
        await Announce(familyId, ct);
        return await Month(familyId, expense.Date.ToString("yyyy-MM", CultureInfo.InvariantCulture), null, ct);
    }

    /// <summary>Stops a monthly series ("Tekrarı durdur"); past months stay.</summary>
    [HttpPatch("{expenseId:guid}/repeat")]
    public async Task<ExpenseMonthDto> Repeat(Guid familyId, Guid expenseId, RepeatRequest request, CancellationToken ct)
    {
        var expense = await FindAsync(familyId, expenseId, ct);
        var root = expense.RepeatOfId is { } r ? await db.Expenses.FirstOrDefaultAsync(e => e.Id == r, ct) ?? expense : expense;
        if (!request.RepeatMonthly)
        {
            root.StopRepeating();
        }

        await db.SaveChangesAsync(ct);
        await Announce(familyId, ct);
        return await Month(familyId, expense.Date.ToString("yyyy-MM", CultureInfo.InvariantCulture), null, ct);
    }

    /// <summary>Records that I paid another adult.</summary>
    [HttpPost("settlements")]
    [ProducesResponseType<ExpenseMonthDto>(201)]
    public async Task<IActionResult> Settle(Guid familyId, SettleRequest request, CancellationToken ct)
    {
        var view = await costs.LoadAsync(familyId, User.UserId(), ct);
        if (view.Adults.All(a => a.Id != request.ToUserId))
        {
            throw new DomainException("expense.payer_not_member", "Pick an adult of this family.");
        }

        if (request.PersonId is { } p && (!view.IsElder(p) || !view.SeesPerson(p)))
        {
            throw new NotFoundException("child.not_found", "Person not found.");
        }

        db.Settlements.Add(new Settlement(familyId, User.UserId(), request.ToUserId, request.Amount, await Today(familyId, ct), clock.GetUtcNow(), request.PersonId));
        await db.SaveChangesAsync(ct);
        await Announce(familyId, ct);
        return StatusCode(201, await Month(familyId, null, request.PersonId?.ToString(), ct));
    }

    [HttpDelete("settlements/{settlementId:guid}")]
    public async Task<ExpenseMonthDto> DeleteSettlement(Guid familyId, Guid settlementId, CancellationToken ct)
    {
        var view = await costs.LoadAsync(familyId, User.UserId(), ct);
        var settlement = await db.Settlements.FirstOrDefaultAsync(s => s.Id == settlementId && s.FamilyId == familyId, ct);
        if (settlement is not null && view.Sees(settlement))
        {
            db.Settlements.Remove(settlement);
            await db.SaveChangesAsync(ct);
        }

        await Announce(familyId, ct);
        return await Month(familyId, null, null, ct);
    }

    /// <summary>"Babam'ın masraflarını kimler paylaşır?"</summary>
    [HttpGet("~/api/v1/families/{familyId:guid}/care-costs/{personId:guid}")]
    public async Task<CareCostSettingsDto> GetSettings(Guid familyId, Guid personId, CancellationToken ct)
    {
        var view = await costs.LoadAsync(familyId, User.UserId(), ct);
        if (!view.IsElder(personId) || !view.SeesPerson(personId))
        {
            throw new NotFoundException("child.not_found", "Person not found.");
        }

        return SettingsDto(personId, view);
    }

    /// <summary>Only an adult who already sees the person's costs changes who shares them. Old costs keep their split.</summary>
    [HttpPut("~/api/v1/families/{familyId:guid}/care-costs/{personId:guid}")]
    public async Task<CareCostSettingsDto> PutSettings(Guid familyId, Guid personId, CareCostSettingsRequest request, CancellationToken ct)
    {
        var me = User.UserId();
        var view = await costs.LoadAsync(familyId, me, ct);
        if (!view.IsElder(personId) || !view.SeesPerson(personId))
        {
            throw new NotFoundException("child.not_found", "Person not found.");
        }

        var adults = view.Adults.Select(a => a.Id).ToHashSet();
        var viewers = request.Viewers ?? [];
        if (request.Sharers.Concat(viewers).Any(id => !adults.Contains(id)))
        {
            throw new DomainException("expense.share_invalid", "Pick adults of this family.");
        }

        var settings = await db.CareCostSettings.FirstOrDefaultAsync(s => s.PersonId == personId, ct);
        if (settings is null)
        {
            settings = new CareCostSettings(familyId, personId, clock.GetUtcNow());
            db.CareCostSettings.Add(settings);
        }

        settings.Set(request.Sharers, request.Weights, viewers);
        if (!settings.Sees(me))
        {
            throw new DomainException("expense.keep_yourself", "Keep yourself as a sharer or viewer.");
        }

        await db.SaveChangesAsync(ct);
        await Announce(familyId, ct);
        return SettingsDto(personId, await costs.LoadAsync(familyId, me, ct));
    }

    private static CareCostSettingsDto SettingsDto(Guid personId, CostAccess.View view)
    {
        var (sharers, weights) = view.SplitFor(personId);
        var viewers = view.Settings.TryGetValue(personId, out var s) ? s.ViewerIds : [];
        return new CareCostSettingsDto(personId, sharers, weights, viewers, view.Adults.Select(a => new ExpenseBalanceDto(a.Id, a.Name, 0)).ToList());
    }

    private static ExpenseDto ToDto(Expense e, CostAccess.View view, IReadOnlyDictionary<Guid, string> names, Guid me) =>
        new(e.Id, e.Title, e.Amount, e.Category.ToString(), e.Date, e.PaidByUserId, names.GetValueOrDefault(e.PaidByUserId), e.ChildId, e.Note, e.ShareOf(me),
            view.IsElder(e.ChildId) ? e.ChildId : null, e.RepeatMonthly, e.RepeatOfId, e.SharedWith, e.SharedWith.Select(e.ShareOf).ToList());

    private static bool InScope(CostAccess.View view, string filter, Guid? personId, Guid? childId) => filter switch
    {
        "home" => !view.IsElder(childId),
        "person" => childId == personId,
        _ => true,
    };

    private static (string Filter, Guid? PersonId) ParsePerson(string? person, CostAccess.View view)
    {
        if (string.IsNullOrEmpty(person) || person == "all")
        {
            return ("all", null);
        }

        if (person == "home")
        {
            return ("home", null);
        }

        return Guid.TryParse(person, out var id) && view.IsElder(id) && view.SeesPerson(id)
            ? ("person", id)
            : throw new NotFoundException("child.not_found", "Person not found.");
    }

    private static DateOnly ParseMonth(string? month, DateOnly today) =>
        month is null
            ? new DateOnly(today.Year, today.Month, 1)
            : DateOnly.TryParseExact(month + "-01", "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var m)
                ? m
                : throw new DomainException("expense.month_invalid", "Month must be yyyy-MM.");

    private async Task<Dictionary<Guid, string>> NamesAsync(CostAccess.View view, IEnumerable<Expense> expenses, IEnumerable<Settlement> settlements, CancellationToken ct)
    {
        var ids = expenses.SelectMany(e => e.SharedWith.Append(e.PaidByUserId)).Concat(settlements.SelectMany(s => new[] { s.FromUserId, s.ToUserId })).Distinct().ToList();
        var names = await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.DisplayName, ct);
        foreach (var a in view.Adults)
        {
            names[a.Id] = a.Name;
        }

        return names;
    }

    private async Task<Expense> FindAsync(Guid familyId, Guid expenseId, CancellationToken ct)
    {
        var view = await costs.LoadAsync(familyId, User.UserId(), ct);
        var expense = await db.Expenses.FirstOrDefaultAsync(e => e.Id == expenseId && e.FamilyId == familyId, ct);
        return expense is not null && view.Sees(expense) ? expense : throw new NotFoundException("expense.not_found", "Expense not found.");
    }

    private async Task<DateOnly> Today(Guid familyId, CancellationToken ct)
    {
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        return FamilyTimeZone.LocalDate(clock.GetUtcNow(), tz);
    }

    private async Task Announce(Guid familyId, CancellationToken ct)
    {
        try
        {
            var adults = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId && m.Role != FamilyRole.Caregiver).Select(m => m.UserId).ToListAsync(ct);
            await hub.Clients.Groups(adults.Select(ChatHub.UserGroup).ToList()).ExpensesChanged(new ExpensesEvent(familyId));
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Realtime expenses event failed");
        }
    }
}

/// <summary>"Her ay tekrarla": adds this month's copy of every repeating expense on its day (the last day for a 31st in a
/// shorter month). Hourly; a month is added at most once per series.</summary>
public class RecurringExpenseJob(HallyDbContext db, TimeProvider clock)
{
    public async Task<int> RunAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var roots = await db.Expenses.Where(e => e.RepeatMonthly).ToListAsync(ct);
        var added = 0;
        foreach (var family in roots.GroupBy(r => r.FamilyId))
        {
            var tz = await db.Families.AsNoTracking().Where(f => f.Id == family.Key).Select(f => f.TimeZoneId).FirstOrDefaultAsync(ct);
            if (tz is null)
            {
                continue;
            }

            var today = FamilyTimeZone.LocalDate(now, tz);
            var monthStart = new DateOnly(today.Year, today.Month, 1);
            foreach (var root in family)
            {
                var day = new DateOnly(today.Year, today.Month, Math.Min(root.Date.Day, DateTime.DaysInMonth(today.Year, today.Month)));
                if (root.Date >= monthStart || today < day
                    || await db.Expenses.AnyAsync(e => e.RepeatOfId == root.Id && e.Date >= monthStart, ct))
                {
                    continue;
                }

                db.Expenses.Add(root.NextCopy(day, now));
                added++;
            }
        }

        await db.SaveChangesAsync(ct);
        return added;
    }
}
