using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.SpecialDays;
using Hally.Domain.Common;
using Hally.Domain.Notifications;
using Hally.Domain.Planning;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record SpecialDayBody(Guid Id, string Kind, string Name, string? Title, Guid? ChildId, int Month, int Day, int? Year, DateOnly NextDate, int DaysLeft,
    int? Turning, bool ParentsOnly, bool RemindWeekBefore, bool RemindDayBefore, bool RemindOnDay);

public record ChildHomeSpecialDaysBody(List<SpecialDayBody>? SpecialDays);

[Collection(ApiCollection.Name)]
public class SpecialDayTests(HallyApiFactory api)
{
    /// <summary>A zone where it is 12:00-12:59 right now, so the morning reminders are due.</summary>
    private string NoonZone()
    {
        var offset = 12 - api.Clock.GetUtcNow().UtcDateTime.Hour;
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

    private async Task<(HttpClient Parent, string F, Guid FamilyId, Guid ChildId, DateOnly Today)> FamilyAsync(string? zone = null)
    {
        zone ??= TestZones.Daytime(api.Clock);
        var parent = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = zone })).Content.ReadFromJsonAsync<FamilyBody>())!;
        var child = (await (await parent.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = "Ela", birthYear = 2019 }))
            .Content.ReadFromJsonAsync<ChildBody>())!;
        return (parent, $"/api/v1/families/{family.Id}", family.Id, child.Id, FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), zone));
    }

    [Fact]
    public void Next_date_rolls_over_and_29_february_falls_on_the_28th()
    {
        var day = new SpecialDay(Guid.NewGuid(), Guid.NewGuid(), DateTimeOffset.UtcNow);
        day.Update(SpecialDayKind.Birthday, "Anneanne", null, 2, 29, 1960, false, true, true, true, new DateOnly(2026, 11, 30));
        day.NextDate(new DateOnly(2026, 11, 30)).Should().Be(new DateOnly(2027, 2, 28));
        day.NextDate(new DateOnly(2028, 1, 1)).Should().Be(new DateOnly(2028, 2, 29));
        day.Turning(new DateOnly(2027, 2, 28)).Should().Be(67);

        day.Update(SpecialDayKind.Anniversary, "Evlilik yıl dönümü", null, 11, 30, 2017, false, true, true, true, new DateOnly(2026, 11, 30));
        day.NextDate(new DateOnly(2026, 11, 30)).Should().Be(new DateOnly(2026, 11, 30), "today still counts");

        var act = () => day.Update(SpecialDayKind.Other, null, null, 4, 31, null, false, true, true, true, new DateOnly(2026, 11, 30));
        act.Should().Throw<DomainException>();
    }

    [Fact]
    public async Task Parents_add_days_with_a_countdown_and_a_childs_birthday_takes_the_birth_year()
    {
        var (parent, f, _, childId, today) = await FamilyAsync();
        var soon = today.AddDays(3);
        var res = await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Birthday", childId, month = soon.Month, day = soon.Day });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var ela = (await res.Content.ReadFromJsonAsync<SpecialDayBody>())!;
        ela.Name.Should().Be("Ela");
        ela.DaysLeft.Should().Be(3);
        ela.Year.Should().Be(2019);
        ela.Turning.Should().Be(soon.Year - 2019);

        var later = today.AddDays(40);
        await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Anniversary", title = "Evlilik yıl dönümü", month = later.Month, day = later.Day, year = 2017, parentsOnly = true });
        (await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Other", month = 1, day = 1 })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "needs a name or a child");

        var list = await parent.GetFromJsonAsync<List<SpecialDayBody>>($"{f}/special-days");
        list!.Select(d => d.Name).Should().Equal("Ela", "Evlilik yıl dönümü");

        var edited = await parent.PutAsJsonAsync($"{f}/special-days/{ela.Id}", new { kind = "Birthday", childId, month = soon.Month, day = soon.Day, year = 2018, remindWeekBefore = false });
        (await edited.Content.ReadFromJsonAsync<SpecialDayBody>())!.RemindWeekBefore.Should().BeFalse();

        (await parent.DeleteAsync($"{f}/special-days/{ela.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await parent.GetFromJsonAsync<List<SpecialDayBody>>($"{f}/special-days"))!.Should().ContainSingle();
    }

    [Fact]
    public async Task Caregivers_do_not_see_a_parents_only_surprise_and_cannot_edit()
    {
        var (parent, f, familyId, childId, today) = await FamilyAsync();
        await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Birthday", childId, month = today.Month, day = today.Day });
        await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Anniversary", title = "Evlilik yıl dönümü", month = 1, day = 10, parentsOnly = true });

        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver" })).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var caregiver = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Zeynep");
        (await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).EnsureSuccessStatusCode();

        var seen = await caregiver.GetFromJsonAsync<List<SpecialDayBody>>($"{f}/special-days");
        seen!.Should().ContainSingle(d => d.Name == "Ela" && d.DaysLeft == 0);
        (await caregiver.PostAsJsonAsync($"{f}/special-days", new { kind = "Other", title = "x", month = 1, day = 1 })).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Parents_get_a_reminder_a_week_before_the_day_before_and_on_the_day_once()
    {
        var (parent, f, familyId, childId, today) = await FamilyAsync(NoonZone());
        var week = today.AddDays(7);
        var tomorrow = today.AddDays(1);
        await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Birthday", childId, month = week.Month, day = week.Day });
        await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Birthday", title = "Anneanne", month = tomorrow.Month, day = tomorrow.Day, year = 1960 });
        await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Anniversary", title = "Evlilik yıl dönümü", month = today.Month, day = today.Day, year = 2017, remindOnDay = false });
        var nine = today.AddDays(9);
        await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Other", title = "Bayram", month = nine.Month, day = nine.Day });

        using var scope = api.Services.CreateScope();
        var job = scope.ServiceProvider.GetRequiredService<SpecialDayService>();
        await job.RemindAsync(default);
        (await job.RemindAsync(default)).Should().Be(0, "once per reminder");

        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var notes = await db.Notifications.Where(n => n.FamilyId == familyId && n.Kind == NotificationKind.SpecialDay).ToListAsync();
        notes.Select(n => (n.Title, n.Body)).Should().BeEquivalentTo(new[]
        {
            ("🎂 Doğum günü · Ela", $"Bir hafta kaldı. {week.Year - 2019} yaşına giriyor."),
            ("🎂 Doğum günü · Anneanne", $"Yarın. {tomorrow.Year - 1960} yaşına giriyor."),
        });
    }

    [Fact]
    public async Task The_childs_phone_sees_the_next_month_but_not_a_surprise()
    {
        var (parent, f, _, childId, today) = await FamilyAsync();
        var soon = today.AddDays(3);
        var far = today.AddDays(60);
        await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Birthday", childId, month = soon.Month, day = soon.Day });
        await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Birthday", title = "Anneanne", month = far.Month, day = far.Day });
        await parent.PostAsJsonAsync($"{f}/special-days", new { kind = "Other", title = "Sürpriz parti", month = soon.Month, day = soon.Day, parentsOnly = true });

        var code = (await (await parent.PostAsync($"{f}/children/{childId}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code })).Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);

        var home = (await kid.GetFromJsonAsync<ChildHomeSpecialDaysBody>("/api/v1/child/home"))!;
        home.SpecialDays.Should().ContainSingle().Which.Should().Match<SpecialDayBody>(d => d.Name == "Ela" && d.DaysLeft == 3 && d.ChildId == childId);
    }
}
