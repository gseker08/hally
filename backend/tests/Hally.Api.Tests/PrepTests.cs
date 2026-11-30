using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Prep;
using Hally.Domain.Common;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record PrepEventBody(Guid Id, string Title);
public record PrepTemplateBody(Guid Id, string Title, string Emoji, List<string> Items, string? Keyword, List<PrepEventBody> Events, string? ReminderTime, bool ChildPhone);
public record PrepItemBody(Guid Id, string Text, bool Done, string? DoneBy, bool DoneByChild);
public record PrepListBody(Guid Id, Guid? TemplateId, string Title, string Emoji, DateOnly Day, Guid? EventId, string? EventTitle, DateTimeOffset? StartsAt,
    List<Guid> ChildIds, bool ChildPhone, DateTimeOffset? CompletedAt, List<PrepItemBody> Items, string? DropOff, string? PickUp);
public record ChildHomePrepBody(List<PrepListBody>? Prep);

[Collection(ApiCollection.Name)]
public class PrepTests(HallyApiFactory api)
{
    /// <summary>A zone where it is 20:00-20:59 right now, so tomorrow's reminder is due.</summary>
    private string EveningZone()
    {
        var offset = 20 - api.Clock.GetUtcNow().UtcDateTime.Hour;
        if (offset < -12)
        {
            offset += 24;
        }

        if (offset > 14)
        {
            offset -= 24;
        }

        return offset == 0 ? "Etc/UTC" : $"Etc/GMT{(offset > 0 ? "-" : "+")}{Math.Abs(offset)}";
    }

    private record Fam(HttpClient Parent, HttpClient Partner, string F, Guid FamilyId, Guid ChildId, string Zone, DateOnly Tomorrow);

    private async Task<Fam> FamilyAsync(string? zone = null)
    {
        zone ??= TestZones.Daytime(api.Clock);
        var parent = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = zone })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var child = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var partner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Mehmet");
        (await partner.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();
        return new Fam(parent, partner, f, family.Id, child.Id, zone, FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), zone).AddDays(1));
    }

    private static async Task<Guid> EventAsync(Fam fam, string title, DateOnly day, double hour, string repeat = "None")
    {
        var start = FamilyTimeZone.StartOfDay(day, fam.Zone).AddHours(hour);
        var res = await fam.Parent.PostIdempotentAsync($"{fam.F}/events",
            new { title, startsAt = start, endsAt = start.AddHours(1), allDay = false, childIds = new[] { fam.ChildId }, repeat });
        res.EnsureSuccessStatusCode();
        return (await res.Content.ReadFromJsonAsync<SavedEventBody>())!.Event.Id;
    }

    private static async Task<List<PrepListBody>> ListsAsync(HttpClient client, Fam fam, DateOnly from, DateOnly? to = null) =>
        (await client.GetFromJsonAsync<List<PrepListBody>>($"{fam.F}/prep-lists?from={from:yyyy-MM-dd}&to={(to ?? from):yyyy-MM-dd}"))!;

    [Fact]
    public async Task Built_in_templates_attach_to_matching_events_with_a_fresh_list_each_week()
    {
        var fam = await FamilyAsync();
        var templates = (await fam.Parent.GetFromJsonAsync<List<PrepTemplateBody>>($"{fam.F}/prep-templates"))!;
        templates.Select(t => t.Title).Should().Equal("Yüzme çantası", "Tatil bavulu", "Hastane çantası", "Okulun ilk günü", "Doğum günü partisi");
        var swim = templates[0];
        (swim.Keyword, swim.ReminderTime, swim.Items.Count).Should().Be(("yüzme", "20:00", 7));

        var lesson = await EventAsync(fam, "YÜZME dersi", fam.Tomorrow, 9.5, repeat: "Weekly");
        await fam.Parent.PutAsJsonAsync($"{fam.F}/events/{lesson}/rides/{fam.Tomorrow:yyyy-MM-dd}/DropOff", new { });
        var nextWeek = fam.Tomorrow.AddDays(7);
        var lists = await ListsAsync(fam.Parent, fam, fam.Tomorrow, nextWeek);
        lists.Select(l => l.Day).Should().Equal(fam.Tomorrow, nextWeek);
        lists[0].Should().Match<PrepListBody>(l => l.Title == "Yüzme çantası" && l.EventId == lesson && l.ChildIds.Single() == fam.ChildId && l.DropOff == "Güler");

        var ticked = (await (await fam.Partner.PutAsJsonAsync($"{fam.F}/prep-lists/{lists[0].Id}/items/{lists[0].Items[0].Id}", new { done = true }))
            .Content.ReadFromJsonAsync<PrepListBody>())!;
        ticked.Items[0].Should().Match<PrepItemBody>(i => i.Done && i.DoneBy == "Mehmet" && !i.DoneByChild);
        (await ListsAsync(fam.Parent, fam, nextWeek)).Single().Items.Should().OnlyContain(i => !i.Done, "next week starts from scratch");
        (await ListsAsync(fam.Parent, fam, fam.Tomorrow, nextWeek)).Should().HaveCount(2, "lists are made once");

        // Without the keyword, untouched upcoming lists go; the ticked one stays.
        await fam.Parent.PutAsJsonAsync($"{fam.F}/prep-templates/{swim.Id}", new { title = swim.Title, emoji = swim.Emoji, items = swim.Items, keyword = (string?)null, reminderTime = "20:00" });
        (await ListsAsync(fam.Parent, fam, fam.Tomorrow, nextWeek)).Select(l => l.Day).Should().Equal(fam.Tomorrow);

        // Attached by hand instead: every occurrence again.
        var attached = (await (await fam.Parent.PutAsync($"{fam.F}/prep-templates/{swim.Id}/events/{lesson}", null)).Content.ReadFromJsonAsync<PrepTemplateBody>())!;
        attached.Events.Single().Title.Should().Be("YÜZME dersi");
        (await ListsAsync(fam.Parent, fam, fam.Tomorrow, nextWeek)).Should().HaveCount(2);
    }

    [Fact]
    public async Task Deleted_lists_and_templates_stay_gone_and_hand_made_lists_work()
    {
        var fam = await FamilyAsync();
        var templates = (await fam.Parent.GetFromJsonAsync<List<PrepTemplateBody>>($"{fam.F}/prep-templates"))!;
        await EventAsync(fam, "Yüzme", fam.Tomorrow, 10);
        var list = (await ListsAsync(fam.Parent, fam, fam.Tomorrow)).Single();
        (await fam.Parent.DeleteAsync($"{fam.F}/prep-lists/{list.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await ListsAsync(fam.Parent, fam, fam.Tomorrow)).Should().BeEmpty("a dismissed event list is not made again");

        (await fam.Parent.DeleteAsync($"{fam.F}/prep-templates/{templates[2].Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await fam.Parent.GetFromJsonAsync<List<PrepTemplateBody>>($"{fam.F}/prep-templates"))!.Should().HaveCount(4, "built-ins are not seeded again");

        var holiday = await fam.Parent.PostAsJsonAsync($"{fam.F}/prep-lists", new { templateId = templates[1].Id, day = fam.Tomorrow.AddDays(3), childIds = new[] { fam.ChildId } });
        holiday.StatusCode.Should().Be(HttpStatusCode.Created);
        var made = (await holiday.Content.ReadFromJsonAsync<PrepListBody>())!;
        made.Items.Should().HaveCount(12);
        var more = (await (await fam.Parent.PostAsJsonAsync($"{fam.F}/prep-lists/{made.Id}/items", new { text = "Kamp sandalyesi" })).Content.ReadFromJsonAsync<PrepListBody>())!;
        more.Items.Last().Text.Should().Be("Kamp sandalyesi");

        var created = await fam.Parent.PostAsJsonAsync($"{fam.F}/prep-templates", new { title = "Kamp", emoji = "⛺", items = new[] { "Çadır", "Uyku tulumu" }, keyword = "kamp" });
        created.StatusCode.Should().Be(HttpStatusCode.Created);
        (await fam.Parent.PostAsJsonAsync($"{fam.F}/prep-templates", new { title = "", items = new[] { "x" } })).StatusCode.Should().Be(HttpStatusCode.BadRequest);
    }

    [Fact]
    public async Task A_caregiver_ticks_but_cannot_change_templates()
    {
        var fam = await FamilyAsync();
        var templates = (await fam.Parent.GetFromJsonAsync<List<PrepTemplateBody>>($"{fam.F}/prep-templates"))!;
        await EventAsync(fam, "Yüzme", fam.Tomorrow, 10);
        var invite = (await (await fam.Parent.PostIdempotentAsync($"{fam.F}/invitations", new { role = "caregiver" })).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var nanny = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        (await nanny.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();

        var list = (await ListsAsync(nanny, fam, fam.Tomorrow)).Single();
        (await nanny.PutAsJsonAsync($"{fam.F}/prep-lists/{list.Id}/items/{list.Items[1].Id}", new { done = true })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await nanny.PutAsJsonAsync($"{fam.F}/prep-templates/{templates[0].Id}", new { title = "x", items = new[] { "y" } })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await nanny.DeleteAsync($"{fam.F}/prep-lists/{list.Id}")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task The_child_ticks_on_their_phone_and_parents_hear_when_it_is_done()
    {
        var fam = await FamilyAsync();
        await fam.Parent.PostAsJsonAsync($"{fam.F}/prep-templates", new { title = "Piknik", emoji = "🧺", items = new[] { "Örtü", "Su" }, keyword = "piknik" });
        await EventAsync(fam, "Piknik", fam.Tomorrow, 11);
        var code = (await (await fam.Parent.PostAsync($"{fam.F}/children/{fam.ChildId}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code })).Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);

        var list = (await kid.GetFromJsonAsync<ChildHomePrepBody>("/api/v1/child/home"))!.Prep!.Single();
        list.Title.Should().Be("Piknik");
        await kid.PutAsJsonAsync($"/api/v1/child/prep/{list.Id}/items/{list.Items[0].Id}", new { done = true });
        var after = (await (await kid.PutAsJsonAsync($"/api/v1/child/prep/{list.Id}/items/{list.Items[1].Id}", new { done = true }))
            .Content.ReadFromJsonAsync<List<PrepListBody>>())!.Single();
        after.CompletedAt.Should().NotBeNull();
        after.Items[1].Should().Match<PrepItemBody>(i => i.DoneBy == "Ela" && i.DoneByChild);

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var notes = await db.Notifications.Where(n => n.FamilyId == fam.FamilyId && n.Kind == NotificationKind.PrepListDone).ToListAsync();
        notes.Should().HaveCount(2, "both parents");
        (notes[0].Title, notes[0].Body).Should().Be(("✓ 🧺 Piknik hazır", "Hazırlayan: Ela"));

        // Unticking and ticking again does not repeat the note.
        await kid.PutAsJsonAsync($"/api/v1/child/prep/{list.Id}/items/{list.Items[1].Id}", new { done = false });
        await kid.PutAsJsonAsync($"/api/v1/child/prep/{list.Id}/items/{list.Items[1].Id}", new { done = true });
        (await db.Notifications.CountAsync(n => n.FamilyId == fam.FamilyId && n.Kind == NotificationKind.PrepListDone)).Should().Be(2);
    }

    [Fact]
    public async Task The_evening_before_parents_get_one_yarin_icin_hazirla()
    {
        var fam = await FamilyAsync(EveningZone());
        await fam.Parent.GetFromJsonAsync<List<PrepTemplateBody>>($"{fam.F}/prep-templates");
        await EventAsync(fam, "Yüzme dersi", fam.Tomorrow, 9);
        await EventAsync(fam, "Doğum günü partisi", fam.Tomorrow, 15);

        using var scope = api.Services.CreateScope();
        var job = scope.ServiceProvider.GetRequiredService<PrepService>();
        await job.EveningAsync(default);
        (await job.EveningAsync(default)).Should().Be(0, "once an evening");

        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var notes = await db.Notifications.Where(n => n.FamilyId == fam.FamilyId && n.Kind == NotificationKind.PrepListsEvening).ToListAsync();
        notes.Should().HaveCount(2, "one per parent");
        notes[0].Title.Should().Be("🎒 Yarın için hazırla");
        notes[0].Body.Should().Be("Yüzme çantası · Ela (7 eksik); Doğum günü partisi · Ela (8 eksik)");
    }
}
