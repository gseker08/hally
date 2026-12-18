using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Expenses;
using Hally.Api.Features.Shopping;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record NeedItemBody(Guid Id, string Text, Guid? AddedByUserId, string? AddedByName, DateTimeOffset? CheckedAt, string? CheckedByName,
    Guid? ForPersonId, bool AddedByPerson, bool NeededToday, bool Health, Guid? TakenByUserId, string? TakenByName, Guid? ExpenseId, decimal? ExpenseAmount);
public record NeedListBody(List<NeedItemBody> Open, List<NeedItemBody> Checked);
public record EasyNeedBody(Guid Id, string Text, bool NeededToday, bool Health, string State, string? By);
public record InboxItemBody(Guid Id, string Kind, string Title, string Body, Guid? TargetId);
public record InboxItemsBody(List<InboxItemBody> Items);
public record CareExpenseBody(Guid Id, string Title, decimal Amount, string Category, DateOnly Date, Guid PaidByUserId, Guid? PersonId, decimal MyShare,
    bool RepeatMonthly, Guid? RepeatOfId, List<Guid> SharedWith, List<decimal> Shares);
public record CareMonthBody(decimal Total, List<CareExpenseBody> Expenses, List<ExpenseBalanceBody> Balances, string Person, List<SettleSuggestionBody> Suggestions);
public record PersonCostBody(Guid UserId, string Name, decimal Paid, decimal Share);
public record CostSummaryBody(decimal Total, decimal PreviousTotal, List<CategoryTotalBody> ByCategory, List<PersonCostBody> People,
    List<SettleSuggestionBody> Transfers, List<MonthTotalBodyX> LastMonths);
public record MonthTotalBodyX(string Month, decimal Total);
public record CareSettingsBody(Guid PersonId, List<Guid> Sharers, List<int>? Weights, List<Guid> Viewers);

/// <summary>"Babam bir şey istedi, kim alacak?" and a relative's care costs shared between siblings.</summary>
[Collection(ApiCollection.Name)]
public class ElderNeedsCostsTests(HallyApiFactory api)
{
    private sealed record Setup(HttpClient Guler, HttpClient Mert, HttpClient Can, Guid FamilyId, Guid GulerId, Guid MertId, Guid CanId, PersonBody Hasan,
        HttpClient Phone, string MertToken);

    private async Task<HttpClient> JoinAsync(HttpClient owner, Guid familyId, string name, object? invite = null)
    {
        var inv = (await (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/invitations", invite)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var client = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", name);
        (await client.PostIdempotentAsync($"/api/v1/invitations/{inv.Token}/accept", null)).IsSuccessStatusCode.Should().BeTrue();
        return client;
    }

    private async Task<Setup> SetUpAsync()
    {
        var guler = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler Şeker");
        var family = (await (await guler.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        // Three adults (two siblings and a spouse) need Plus; the free plan has two.
        await guler.MakePlusAsync(family.Id);
        var mert = await JoinAsync(guler, family.Id, "Mert Şeker");
        var can = await JoinAsync(guler, family.Id, "Can Yılmaz");
        var hasan = (await (await guler.PostIdempotentAsync($"/api/v1/families/{family.Id}/children",
            new { firstName = "Hasan", birthYear = 1945, kind = "Elder", relation = "Father", consent = true })).Content.ReadFromJsonAsync<PersonBody>())!;
        var code = (await (await guler.PostAsync($"/api/v1/families/{family.Id}/children/{hasan.Id}/pairing-code", null))
            .Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code, deviceName = "Babamın telefonu" }))
            .Content.ReadFromJsonAsync<PairResultBody>())!;
        var phone = api.CreateClient();
        phone.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        var mertToken = $"mert-{Guid.NewGuid():N}";
        await mert.PutAsJsonAsync("/api/v1/me/devices", new { platform = "android", token = mertToken });
        var members = (await guler.GetFromJsonAsync<FamilyBody>($"/api/v1/families/{family.Id}"))!.Members;
        Guid Id(string n) => members.First(m => m.DisplayName.StartsWith(n)).UserId;
        return new Setup(guler, mert, can, family.Id, Id("Güler"), Id("Mert"), Id("Can"), hasan, phone, mertToken);
    }

    [Fact]
    public async Task Babam_adds_a_need_and_the_first_sibling_takes_it()
    {
        var s = await SetUpAsync();
        var before = api.Push.Sent.Count;
        var res = await s.Phone.PostAsJsonAsync("/api/v1/elder/needs", new { text = "bez, ekmek", neededToday = true });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var mine = (await res.Content.ReadFromJsonAsync<List<EasyNeedBody>>())!;
        mine.Select(n => n.State).Should().AllBe("Open");

        // Asking again does not add it twice.
        (await (await s.Phone.PostAsJsonAsync("/api/v1/elder/needs", new { text = "Bez" })).Content.ReadFromJsonAsync<List<EasyNeedBody>>())!.Should().HaveCount(2);

        // One "kim alacak?" with Ben alırım per adult.
        var push = api.Push.Sent.Skip(before).Single(p => p.Token == s.MertToken);
        push.Message.Data["kind"].Should().Be("ElderNeedAdded");
        push.Message.Data.Should().ContainKey("shoppingItemId");
        push.Message.Title.Should().Be("Hasan bir şey istedi: bez, ekmek");

        var url = $"/api/v1/families/{s.FamilyId}/shopping";
        var list = (await s.Guler.GetFromJsonAsync<NeedListBody>(url))!;
        var diaper = list.Open.Single(i => i.Text == "bez");
        diaper.ForPersonId.Should().Be(s.Hasan.Id);
        diaper.AddedByPerson.Should().BeTrue();
        diaper.AddedByName.Should().Be("Hasan");
        diaper.NeededToday.Should().BeTrue();

        (await s.Mert.PostAsync($"{url}/items/{diaper.Id}/take", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        (await s.Guler.PostAsync($"{url}/items/{diaper.Id}/take", null)).StatusCode.Should().Be(HttpStatusCode.Conflict);
        (await s.Guler.GetFromJsonAsync<InboxItemsBody>("/api/v1/me/notifications"))!.Items
            .Should().Contain(n => n.Kind == "ElderNeedTaken" && n.Title == "Mert alıyor: bez");

        var onPhone = (await s.Phone.GetFromJsonAsync<List<EasyNeedBody>>("/api/v1/elder/needs"))!;
        onPhone.Single(n => n.Text == "bez").Should().Match<EasyNeedBody>(n => n.State == "Taken" && n.By == "Mert");

        // Bought: shows as bought by Mert on Babam's phone.
        await s.Mert.PatchAsJsonAsync($"{url}/items/{diaper.Id}", new { @checked = true });
        (await s.Phone.GetFromJsonAsync<List<EasyNeedBody>>("/api/v1/elder/needs"))!.Single(n => n.Text == "bez").State.Should().Be("Bought");
    }

    [Fact]
    public async Task Nobody_taking_a_need_for_today_brings_one_reminder()
    {
        var s = await SetUpAsync();
        await s.Phone.PostAsJsonAsync("/api/v1/elder/needs", new { text = "süt", neededToday = true });
        api.Clock.Advance(TimeSpan.FromHours(3.5));
        try
        {
            using var scope = api.Services.CreateScope();
            var job = scope.ServiceProvider.GetRequiredService<ElderNeedService>();
            (await job.RemindAsync(default)).Should().BeGreaterThanOrEqualTo(3);
            await job.RemindAsync(default);
            (await s.Mert.GetFromJsonAsync<InboxItemsBody>("/api/v1/me/notifications"))!.Items.Count(n => n.Kind == "ElderNeedOpen").Should().Be(1);
        }
        finally
        {
            api.Clock.Advance(TimeSpan.FromHours(-3.5));
        }
    }

    [Fact]
    public async Task A_health_need_is_hidden_from_a_caregiver_without_the_health_permission()
    {
        var s = await SetUpAsync();
        var nanny = await JoinAsync(s.Guler, s.FamilyId, "Ayşe", new { role = "Caregiver" });
        await s.Phone.PostAsJsonAsync("/api/v1/elder/needs", new { text = "Tansiyon ilacı", health = true });
        await s.Phone.PostAsJsonAsync("/api/v1/elder/needs", new { text = "Ekmek" });
        var url = $"/api/v1/families/{s.FamilyId}/shopping";
        (await nanny.GetFromJsonAsync<NeedListBody>(url))!.Open.Select(i => i.Text).Should().Equal("Ekmek");
        (await s.Mert.GetFromJsonAsync<NeedListBody>(url))!.Open.Should().HaveCount(2);
    }

    [Fact]
    public async Task Care_costs_are_split_between_the_chosen_siblings_and_hidden_from_the_others()
    {
        var s = await SetUpAsync();
        var f = $"/api/v1/families/{s.FamilyId}";
        // Babam's costs: Güler and Mert, 60/40. Can (Güler's spouse) does not share or see them.
        var set = await s.Guler.PutAsJsonAsync($"{f}/care-costs/{s.Hasan.Id}", new { sharers = new[] { s.GulerId, s.MertId }, weights = new[] { 60, 40 } });
        set.StatusCode.Should().Be(HttpStatusCode.OK);
        (await s.Can.GetAsync($"{f}/care-costs/{s.Hasan.Id}")).StatusCode.Should().Be(HttpStatusCode.NotFound);

        var add = await s.Guler.PostAsJsonAsync($"{f}/expenses",
            new { title = "Bakıcı", amount = 10000m, category = "CareStaff", childId = s.Hasan.Id, repeatMonthly = true });
        add.StatusCode.Should().Be(HttpStatusCode.Created);
        await s.Mert.PostAsJsonAsync($"{f}/expenses", new { title = "Eczane", amount = 1000m, category = "Medicine", childId = s.Hasan.Id });
        await s.Can.PostAsJsonAsync($"{f}/expenses", new { title = "Okul", amount = 300m, category = "School" });

        var mine = (await s.Mert.GetFromJsonAsync<CareMonthBody>($"{f}/expenses?person={s.Hasan.Id}"))!;
        mine.Total.Should().Be(11000m);
        mine.Expenses.Single(e => e.Title == "Bakıcı").Should().Match<CareExpenseBody>(e => e.MyShare == 4000m && e.RepeatMonthly && e.PersonId == s.Hasan.Id);
        // Güler paid 10000 (share 6600), Mert 1000 (share 4400): Mert owes Güler 3400.
        mine.Suggestions.Should().ContainSingle().Which.Should().Match<SettleSuggestionBody>(x => x.FromUserId == s.MertId && x.ToUserId == s.GulerId && x.Amount == 3400m);

        var cans = (await s.Can.GetFromJsonAsync<CareMonthBody>($"{f}/expenses"))!;
        cans.Expenses.Select(e => e.Title).Should().Equal("Okul");

        // The downloaded account file follows the same rule.
        (await s.Can.GetStringAsync("/api/v1/me/export")).Should().Contain("Okul").And.NotContain("Eczane").And.NotContain("10000");
        (await s.Mert.GetStringAsync("/api/v1/me/export")).Should().Contain("Eczane").And.Contain("Bakıcı");
        (await s.Can.GetAsync($"{f}/expenses?person={s.Hasan.Id}")).StatusCode.Should().Be(HttpStatusCode.NotFound);

        var home = (await s.Guler.GetFromJsonAsync<CareMonthBody>($"{f}/expenses?person=home"))!;
        home.Expenses.Select(e => e.Title).Should().Equal("Okul");

        var summary = (await s.Guler.GetFromJsonAsync<CostSummaryBody>($"{f}/expenses/summary?person={s.Hasan.Id}"))!;
        summary.Total.Should().Be(11000m);
        summary.People.Single(p => p.UserId == s.GulerId).Should().Match<PersonCostBody>(p => p.Paid == 10000m && p.Share == 6600m);
        summary.LastMonths.Should().HaveCount(6);

        // Settling Babam's balance clears it.
        (await s.Mert.PostAsJsonAsync($"{f}/expenses/settlements", new { toUserId = s.GulerId, amount = 3400m, personId = s.Hasan.Id }))
            .StatusCode.Should().Be(HttpStatusCode.Created);
        (await s.Guler.GetFromJsonAsync<CareMonthBody>($"{f}/expenses?person={s.Hasan.Id}"))!.Suggestions.Should().BeEmpty();

        // Can can be allowed to see without sharing.
        await s.Guler.PutAsJsonAsync($"{f}/care-costs/{s.Hasan.Id}", new { sharers = new[] { s.GulerId, s.MertId }, weights = new[] { 60, 40 }, viewers = new[] { s.CanId } });
        (await s.Can.GetFromJsonAsync<CareMonthBody>($"{f}/expenses?person={s.Hasan.Id}"))!.Expenses.Should().HaveCount(2);
    }

    [Fact]
    public async Task A_monthly_cost_is_added_again_next_month_once()
    {
        var s = await SetUpAsync();
        var f = $"/api/v1/families/{s.FamilyId}";
        var today = DateOnly.FromDateTime(api.Clock.GetUtcNow().UtcDateTime);
        await s.Guler.PostAsJsonAsync($"{f}/expenses", new
        {
            title = "Bakıcı",
            amount = 9000m,
            category = "CareStaff",
            childId = s.Hasan.Id,
            repeatMonthly = true,
            date = today.AddDays(-today.Day + 1)
        });
        var shift = TimeSpan.FromDays(DateTime.DaysInMonth(today.Year, today.Month) - today.Day + 2);
        api.Clock.Advance(shift);
        try
        {
            using var scope = api.Services.CreateScope();
            var job = scope.ServiceProvider.GetRequiredService<RecurringExpenseJob>();
            (await job.RunAsync(default)).Should().BeGreaterThanOrEqualTo(1);
            var next = (await s.Guler.GetFromJsonAsync<CareMonthBody>($"{f}/expenses?person={s.Hasan.Id}"))!;
            next.Expenses.Should().ContainSingle().Which.RepeatOfId.Should().NotBeNull();
            await job.RunAsync(default);
            (await s.Guler.GetFromJsonAsync<CareMonthBody>($"{f}/expenses?person={s.Hasan.Id}"))!.Expenses.Should().ContainSingle();
        }
        finally
        {
            api.Clock.Advance(-shift);
        }
    }

    [Fact]
    public async Task Buying_a_need_can_write_its_cost()
    {
        var s = await SetUpAsync();
        var f = $"/api/v1/families/{s.FamilyId}";
        var added = (await (await s.Guler.PostAsJsonAsync($"{f}/shopping/items", new { text = "Islak mendil", forPersonId = s.Hasan.Id }))
            .Content.ReadFromJsonAsync<AddNeedBody>())!.Added.Single();
        await s.Guler.PatchAsJsonAsync($"{f}/shopping/items/{added.Id}", new { @checked = true });
        (await s.Guler.PostAsJsonAsync($"{f}/expenses", new { title = "Islak mendil", amount = 240m, category = "CareSupplies", childId = s.Hasan.Id, shoppingItemId = added.Id }))
            .StatusCode.Should().Be(HttpStatusCode.Created);
        var bought = (await s.Guler.GetFromJsonAsync<NeedListBody>($"{f}/shopping"))!.Checked.Single();
        bought.ExpenseAmount.Should().Be(240m);
        bought.TakenByName.Should().Be("Güler Şeker");
    }
}

public record AddNeedBody(List<NeedItemBody> Added);
