using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

/// <summary>Findings of the 2026-12-19 data leak test: each test pins one closed gap.</summary>
[Collection(ApiCollection.Name)]
public class DataLeakTests(HallyApiFactory api)
{
    private async Task<(HttpClient Parent, HttpClient Nanny, Guid FamilyId, Guid NannyId, string F, ChildBody Ela, ChildBody Deniz)> FamilyAsync()
    {
        var parent = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        var family = (await (await parent.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        var f = $"/api/v1/families/{family.Id}";
        var ela = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Ela" })).Content.ReadFromJsonAsync<ChildBody>())!;
        var deniz = (await (await parent.PostIdempotentAsync($"{f}/children", new { firstName = "Deniz" })).Content.ReadFromJsonAsync<ChildBody>())!;
        await parent.GiveHealthConsentAsync(f, ela.Id);
        var invite = (await (await parent.PostIdempotentAsync($"{f}/invitations", new { role = "caregiver", childIds = new[] { ela.Id }, canSeeHealth = true }))
            .Content.ReadFromJsonAsync<RoleInvitationBody>())!;
        var nanny = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Zeynep");
        (await nanny.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        return (parent, nanny, family.Id, (await nanny.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id, f, ela, deniz);
    }

    [Fact]
    public async Task A_caregiver_whose_access_ended_gets_no_message_or_notice_before_the_hourly_job_removes_them()
    {
        var (parent, nanny, familyId, nannyId, f, ela, _) = await FamilyAsync();
        var device = $"nanny-{Guid.NewGuid():N}";
        (await nanny.PutAsJsonAsync("/api/v1/me/devices", new { platform = "android", token = device })).StatusCode.Should().Be(HttpStatusCode.NoContent);
        (await parent.PutAsJsonAsync($"{f}/children/{ela.Id}/measurements/ranges/Temperature", new { min = 35, max = 38 })).StatusCode.Should().Be(HttpStatusCode.OK);

        int Pushes(string text)
        {
            lock (api.Push.Sent)
            {
                return api.Push.Sent.Count(p => p.Token == device && (p.Message.Body.Contains(text) || p.Message.Title.Contains(text)));
            }
        }

        Task<HttpResponseMessage> Say(string body) => parent.PostIdempotentAsync($"{f}/chats/family/messages", new { body });
        Task<HttpResponseMessage> Fever(double value) => parent.PostIdempotentAsync($"{f}/children/{ela.Id}/measurements", new { kind = "Temperature", value });

        (await Say("ilk mesaj")).StatusCode.Should().Be(HttpStatusCode.Created);
        (await Fever(39.1)).IsSuccessStatusCode.Should().BeTrue();
        Pushes("ilk mesaj").Should().Be(1);

        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        var past = api.Clock.GetUtcNow().AddMinutes(-1);
        await db.FamilyMembers.Where(m => m.FamilyId == familyId && m.UserId == nannyId).ExecuteUpdateAsync(u => u.SetProperty(m => m.AccessUntil, past));
        var before = await db.Notifications.CountAsync(n => n.UserId == nannyId);
        before.Should().BeGreaterThan(0, "while she had access the fever alert reached her");

        (await Say("gizli mesaj")).StatusCode.Should().Be(HttpStatusCode.Created);
        (await Fever(39.4)).IsSuccessStatusCode.Should().BeTrue();
        Pushes("gizli mesaj").Should().Be(0);
        (await db.Notifications.CountAsync(n => n.UserId == nannyId)).Should().Be(before);
    }

    [Fact]
    public async Task A_caregivers_prep_templates_name_only_events_of_their_own_children()
    {
        var (parent, nanny, _, _, f, ela, deniz) = await FamilyAsync();
        async Task<Guid> Event(string title, Guid childId) => (await (await parent.PostIdempotentAsync($"{f}/events",
            new { title, startsAt = api.Clock.GetUtcNow().AddDays(1), endsAt = api.Clock.GetUtcNow().AddDays(1).AddHours(1), childIds = new[] { childId } }))
            .Content.ReadFromJsonAsync<System.Text.Json.JsonElement>()).GetProperty("event").GetProperty("id").GetGuid();
        var mine = await Event("Ela yüzme", ela.Id);
        var other = await Event("Deniz psikolog", deniz.Id);
        var template = (await parent.GetFromJsonAsync<List<PrepTemplateBody>>($"{f}/prep-templates"))![0];
        foreach (var id in new[] { mine, other })
        {
            (await parent.PutAsync($"{f}/prep-templates/{template.Id}/events/{id}", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        }

        (await parent.GetStringAsync($"{f}/prep-templates")).Should().Contain(mine.ToString()).And.Contain(other.ToString());
        (await nanny.GetStringAsync($"{f}/prep-templates")).Should().Contain(mine.ToString()).And.NotContain(other.ToString());
    }
}
