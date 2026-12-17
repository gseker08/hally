using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Domain.Common;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

public record PregnancyViewerBody(Guid UserId, string View);
public record PregnancyBody(Guid Id, string View, bool Mine, Guid CarrierUserId, string? CarrierName, string? Nickname, DateOnly? DueDate, string DueMonth,
    int DaysLeft, int? Week, int? DayOfWeek, int? Trimester, bool ShowToChildren, DateTimeOffset? BornAt, Guid? BornChildId, List<PregnancyViewerBody>? Sharing);
public record SiblingBody(int DaysLeft, int BabyCount = 1);
public record ChildHomeSiblingBody(SiblingBody? Sibling);

[Collection(ApiCollection.Name)]
public class PregnancyTests(HallyApiFactory api)
{
    private static string Email() => $"{Guid.NewGuid():N}@example.com";

    private sealed record Family(HttpClient Guler, Guid GulerId, HttpClient Mert, Guid MertId, HttpClient Caregiver, Guid CaregiverId,
        HttpClient Relative, Guid RelativeId, string Url, Guid FamilyId, DateOnly Today);

    private async Task<Family> FamilyAsync()
    {
        var guler = await api.SignInAsync(Email(), "Güler");
        var family = (await (await guler.PostIdempotentAsync("/api/v1/families", new { name = "Şeker", timeZoneId = TestZones.Daytime(api.Clock) }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var parentInvite = (await (await guler.PostIdempotentAsync($"{f}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var mert = await api.SignInAsync(Email(), "Mert");
        (await mert.PostIdempotentAsync($"/api/v1/invitations/{parentInvite.Token}/accept", null)).EnsureSuccessStatusCode();
        var careInvite = (await (await guler.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver" })).Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var ayse = await api.SignInAsync(Email(), "Ayşe");
        (await ayse.PostIdempotentAsync($"/api/v1/invitations/{careInvite.Token}/accept", null)).EnsureSuccessStatusCode();
        var relInvite = (await (await guler.PostIdempotentAsync($"{f}/invitations", new { role = "relative", kinship = "MaternalAunt" }))
            .Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var zeynep = await api.SignInAsync(Email(), "Zeynep");
        (await zeynep.PostIdempotentAsync($"/api/v1/invitations/{relInvite.Token}/accept", null)).EnsureSuccessStatusCode();
        var members = (await guler.GetFromJsonAsync<List<MemberBody>>($"{f}/members"))!;
        Guid Id(string name) => members.Single(m => m.DisplayName == name).UserId;
        var today = FamilyTimeZone.LocalDate(api.Clock.GetUtcNow(), family.TimeZoneId);
        return new Family(guler, Id("Güler"), mert, Id("Mert"), ayse, Id("Ayşe"), zeynep, Id("Zeynep"), f, family.Id, today);
    }

    private static async Task<PregnancyBody> AddAsync(Family x, int daysLeft = 112) =>
        (await (await x.Guler.PostIdempotentAsync($"{x.Url}/pregnancies",
            new { nickname = "Fıstık", dueDate = x.Today.AddDays(daysLeft), consent = true })).Content.ReadFromJsonAsync<PregnancyBody>())!;

    [Fact]
    public async Task Needs_consent_and_is_only_the_pregnant_persons_until_shared()
    {
        var x = await FamilyAsync();
        (await x.Guler.PostIdempotentAsync($"{x.Url}/pregnancies", new { dueDate = x.Today.AddDays(100), consent = false }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await x.Caregiver.PostIdempotentAsync($"{x.Url}/pregnancies", new { dueDate = x.Today.AddDays(100), consent = true }))
            .StatusCode.Should().Be(HttpStatusCode.Forbidden, "only a parent adds one, for themselves");

        var p = await AddAsync(x);
        p.Mine.Should().BeTrue();
        p.View.Should().Be("Full");
        p.DaysLeft.Should().Be(112);
        p.Week.Should().Be(24);
        p.DayOfWeek.Should().Be(0);
        p.Trimester.Should().Be(2);
        p.Sharing.Should().BeEmpty();
        (await x.Guler.PostIdempotentAsync($"{x.Url}/pregnancies", new { dueDate = x.Today.AddDays(90), consent = true }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "one at a time");

        foreach (var other in new[] { x.Mert, x.Caregiver, x.Relative })
        {
            (await other.GetFromJsonAsync<List<PregnancyBody>>($"{x.Url}/pregnancies")).Should().BeEmpty();
            (await other.GetAsync($"{x.Url}/pregnancies/{p.Id}")).StatusCode.Should().Be(HttpStatusCode.NotFound);
        }

        (await x.Mert.PutAsJsonAsync($"{x.Url}/pregnancies/{p.Id}", new { dueDate = x.Today.AddDays(10) })).StatusCode.Should().Be(HttpStatusCode.NotFound);

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        (await db.ConsentRecords.CountAsync(r => r.UserId == x.GulerId && r.Kind == Hally.Domain.Privacy.ConsentKind.Pregnancy)).Should().Be(1);
    }

    [Fact]
    public async Task Sharing_gives_the_partner_everything_and_others_only_the_countdown()
    {
        var x = await FamilyAsync();
        var p = await AddAsync(x);
        var url = $"{x.Url}/pregnancies/{p.Id}";

        (await x.Guler.PutAsJsonAsync($"{url}/sharing", new { viewers = new[] { new { userId = x.CaregiverId, view = "Full" } }, showToChildren = false }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "a caregiver can get the countdown only");
        (await x.Guler.PutAsJsonAsync($"{url}/sharing", new { viewers = new[] { new { userId = Guid.NewGuid(), view = "Countdown" } }, showToChildren = false }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "nobody outside the family");

        var shared = (await (await x.Guler.PutAsJsonAsync($"{url}/sharing", new
        {
            viewers = new[] { new { userId = x.MertId, view = "Full" }, new { userId = x.RelativeId, view = "Countdown" } },
            showToChildren = true,
        })).Content.ReadFromJsonAsync<PregnancyBody>())!;
        shared.Sharing.Should().BeEquivalentTo([new PregnancyViewerBody(x.MertId, "Full"), new PregnancyViewerBody(x.RelativeId, "Countdown")]);

        var mert = (await x.Mert.GetFromJsonAsync<List<PregnancyBody>>($"{x.Url}/pregnancies"))!.Single();
        mert.View.Should().Be("Full");
        mert.Mine.Should().BeFalse();
        mert.Week.Should().Be(24);
        mert.Sharing.Should().BeNull("only the pregnant person sees who sees it");
        (await x.Mert.PutAsJsonAsync($"{url}/sharing", new { viewers = Array.Empty<object>(), showToChildren = false }))
            .StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await x.Mert.DeleteAsync(url)).StatusCode.Should().Be(HttpStatusCode.Forbidden);

        var zeynep = (await x.Relative.GetFromJsonAsync<List<PregnancyBody>>($"{x.Url}/pregnancies"))!.Single();
        zeynep.View.Should().Be("Countdown");
        zeynep.DaysLeft.Should().Be(112);
        zeynep.DueDate.Should().BeNull();
        zeynep.Week.Should().BeNull();
        zeynep.DueMonth.Should().Be($"{x.Today.AddDays(112):yyyy-MM}");
        (await x.Caregiver.GetFromJsonAsync<List<PregnancyBody>>($"{x.Url}/pregnancies")).Should().BeEmpty();

        // Mert leaves the family: he no longer sees it.
        (await x.Mert.PostAsync($"{x.Url}/leave", null)).StatusCode.Should().Be(HttpStatusCode.NoContent);
        var after = (await x.Guler.GetFromJsonAsync<PregnancyBody>(url))!;
        after.Sharing.Should().BeEquivalentTo([new PregnancyViewerBody(x.RelativeId, "Countdown")]);
    }

    [Fact]
    public async Task A_childs_phone_shows_only_the_days_left_when_allowed()
    {
        var x = await FamilyAsync();
        var child = (await (await x.Guler.PostIdempotentAsync($"{x.Url}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var code = (await (await x.Guler.PostAsync($"{x.Url}/children/{child.Id}/pairing-code", null)).Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code })).Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);

        var p = await AddAsync(x, 50);
        (await kid.GetFromJsonAsync<ChildHomeSiblingBody>("/api/v1/child/home"))!.Sibling.Should().BeNull();
        (await x.Guler.PutAsJsonAsync($"{x.Url}/pregnancies/{p.Id}/sharing", new { viewers = Array.Empty<object>(), showToChildren = true })).EnsureSuccessStatusCode();
        (await kid.GetFromJsonAsync<ChildHomeSiblingBody>("/api/v1/child/home"))!.Sibling.Should().Be(new SiblingBody(50));
    }

    [Fact]
    public async Task Born_turns_the_pregnancy_into_a_child_and_keeps_or_deletes_the_record()
    {
        var x = await FamilyAsync();
        var p = await AddAsync(x, 3);
        var url = $"{x.Url}/pregnancies/{p.Id}";
        (await x.Mert.PostIdempotentAsync($"{url}/born", new { firstName = "Can", bornOn = x.Today }))
            .StatusCode.Should().Be(HttpStatusCode.NotFound, "not shared with him yet");
        (await x.Guler.PutAsJsonAsync($"{url}/sharing", new { viewers = new[] { new { userId = x.MertId, view = "Full" } }, showToChildren = false })).EnsureSuccessStatusCode();

        (await x.Mert.PostIdempotentAsync($"{url}/born", new { firstName = "Can", bornOn = x.Today, weightKg = 3.2m }))
            .StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity, "the baby's health card needs a consent");
        var res = await x.Mert.PostIdempotentAsync($"{url}/born", new { firstName = "Can", bornOn = x.Today, weightKg = 3.2m, healthConsent = true });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var can = (await res.Content.ReadFromJsonAsync<ChildBody>())!;
        can.FirstName.Should().Be("Can");

        (await x.Guler.GetFromJsonAsync<List<PregnancyBody>>($"{x.Url}/pregnancies")).Should().BeEmpty("it is no longer active");
        var archived = (await x.Guler.GetFromJsonAsync<List<PregnancyBody>>($"{x.Url}/pregnancies?archived=true"))!.Single();
        archived.BornChildId.Should().Be(can.Id);
        (await x.Guler.PostIdempotentAsync($"{url}/born", new { firstName = "Can", bornOn = x.Today })).StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);

        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            (await db.GrowthMeasurements.SingleAsync(g => g.ChildId == can.Id)).WeightKg.Should().Be(3.2m);
            (await db.Children.SingleAsync(c => c.Id == can.Id)).BornOn.Should().Be(x.Today, "the baby diary counts weeks from it");
        }

        // A second pregnancy, born without keeping the record: it is deleted.
        var q = await AddAsync(x, 1);
        (await x.Guler.PostIdempotentAsync($"{x.Url}/pregnancies/{q.Id}/born", new { firstName = "Su", bornOn = x.Today, keepRecords = false }))
            .StatusCode.Should().Be(HttpStatusCode.Created);
        (await x.Guler.GetFromJsonAsync<List<PregnancyBody>>($"{x.Url}/pregnancies?archived=true")).Should().ContainSingle();
    }

    [Fact]
    public async Task Leaving_the_family_takes_the_pregnancy_away_and_export_keeps_it_from_the_partner()
    {
        var x = await FamilyAsync();
        var p = await AddAsync(x);
        // Logged before sharing, so Mert gets no "ilk kıpırtı" notification (his own notifications are his to export).
        (await x.Guler.PostIdempotentAsync($"{x.Url}/pregnancies/{p.Id}/kicks", new { note = "Kanepede-dışa-aktarım" })).EnsureSuccessStatusCode();
        (await x.Guler.PutAsJsonAsync($"{x.Url}/pregnancies/{p.Id}/sharing", new { viewers = new[] { new { userId = x.MertId, view = "Full" } }, showToChildren = false }))
            .EnsureSuccessStatusCode();

        var mertExport = await x.Mert.GetStringAsync("/api/v1/me/export");
        mertExport.Should().NotContain(p.Id.ToString(), "health data stays the pregnant person's own in an export");
        mertExport.Should().NotContain("Kanepede-dışa-aktarım", "so do the kicks and everything else hanging off the pregnancy");
        var gulerExport = await x.Guler.GetStringAsync("/api/v1/me/export");
        gulerExport.Should().Contain(p.Id.ToString());
        gulerExport.Should().Contain("Kanepede-dışa-aktarım");

        (await x.Guler.PostAsync($"{x.Url}/leave", null)).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await x.Mert.GetFromJsonAsync<List<PregnancyBody>>($"{x.Url}/pregnancies")).Should().BeEmpty();
    }
}
