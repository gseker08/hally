using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using FluentAssertions;
using Hally.Domain.Billing;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace Hally.Api.Tests;

/// <summary>Fixes from the 2026-12-07 audit: free Plus through re-created accounts, invite-code farming,
/// who may send a voice message to the AI service and how often.</summary>
[Collection(ApiCollection.Name)]
public class AuditFixTests(HallyApiFactory api)
{
    private async Task<(HttpClient Client, Guid FamilyId)> Family(string email, string name = "Yılmaz")
    {
        var client = await api.SignInAsync(email, "Ayşe");
        var res = await client.PostIdempotentAsync("/api/v1/families", new { name, timeZoneId = "Europe/Istanbul" });
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        return (client, (await res.Content.ReadFromJsonAsync<FamilyBody>())!.Id);
    }

    private static async Task<string?> Code(HttpResponseMessage res) =>
        (await res.Content.ReadFromJsonAsync<JsonElement>()).TryGetProperty("code", out var c) ? c.GetString() : null;

    [Fact]
    public async Task Deleting_the_account_and_signing_in_again_does_not_bring_the_trial_back()
    {
        var email = $"{Guid.NewGuid():N}@example.com";
        var (first, firstFamily) = await Family(email);
        (await first.PostIdempotentAsync($"/api/v1/families/{firstFamily}/subscription/trial", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        (await first.DeleteAsync("/api/v1/me?confirm=true")).StatusCode.Should().Be(HttpStatusCode.NoContent);

        var (again, newFamily) = await Family(email);
        (await again.GetFromJsonAsync<EntitlementBody>($"/api/v1/families/{newFamily}/entitlements"))!.TrialAvailable.Should().BeFalse();
        var res = await again.PostIdempotentAsync($"/api/v1/families/{newFamily}/subscription/trial", null);
        res.StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await Code(res)).Should().Be("billing.trial_unavailable");

        // Only a one-way hash is kept, never the email.
        using var scope = api.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
        (await db.UsedOffers.AnyAsync(o => o.IdentityHash.Contains("@"))).Should().BeFalse();
    }

    [Fact]
    public async Task An_invite_code_gifts_one_account_once_and_deleted_families_still_count_toward_the_cap()
    {
        var (inviter, inviterFamily) = await Family($"{Guid.NewGuid():N}@example.com", "Davet");
        var code = (await inviter.GetFromJsonAsync<ReferralBody>($"/api/v1/families/{inviterFamily}/referral"))!.Code;

        var email = $"{Guid.NewGuid():N}@example.com";
        var (fake, fakeFamily) = await Family(email, "Sahte");
        (await fake.PostIdempotentAsync($"/api/v1/families/{fakeFamily}/referral/redeem", new { code })).StatusCode.Should().Be(HttpStatusCode.OK);
        (await fake.DeleteAsync("/api/v1/me?confirm=true")).StatusCode.Should().Be(HttpStatusCode.NoContent);

        using (var scope = api.Services.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HallyDbContext>();
            (await db.Referrals.CountAsync(r => r.ReferrerFamilyId == inviterFamily)).Should().Be(1, "the row outlives the deleted family");
        }

        var (again, againFamily) = await Family(email, "Sahte 2");
        var res = await again.PostIdempotentAsync($"/api/v1/families/{againFamily}/referral/redeem", new { code });
        res.StatusCode.Should().Be(HttpStatusCode.UnprocessableEntity);
        (await Code(res)).Should().Be("referral.already_used");
        (await inviter.GetFromJsonAsync<ReferralBody>($"/api/v1/families/{inviterFamily}/referral"))!.Joined.Should().Be(1);
    }

    private static readonly byte[] M4a = [0, 0, 0, 0x18, (byte)'f', (byte)'t', (byte)'y', (byte)'p', (byte)'M', (byte)'4', (byte)'A', (byte)' ', 0, 0, 0, 0];

    private static Task<HttpResponseMessage> SendVoice(HttpClient from, Guid familyId)
    {
        var form = new MultipartFormDataContent();
        var file = new ByteArrayContent(M4a);
        file.Headers.ContentType = new MediaTypeHeaderValue("audio/mp4");
        form.Add(file, "file", "voice.m4a");
        form.Add(new StringContent("3000"), "durationMs");
        var request = new HttpRequestMessage(HttpMethod.Post, $"/api/v1/families/{familyId}/chats/family/voice") { Content = form };
        request.Headers.Add("Idempotency-Key", Guid.NewGuid().ToString());
        return from.SendAsync(request);
    }

    [Fact]
    public async Task Only_the_speaker_or_a_parent_turns_a_voice_message_into_text_and_it_counts_as_an_ai_use()
    {
        var (parent, familyId) = await Family($"{Guid.NewGuid():N}@example.com");
        var invite = (await (await parent.PostIdempotentAsync($"/api/v1/families/{familyId}/invitations", new { role = "caregiver" }))
            .Content.ReadFromJsonAsync<InvitationBody>())!;
        var caregiver = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Bakıcı");
        (await caregiver.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);

        var fromParent = (await (await SendVoice(parent, familyId)).Content.ReadFromJsonAsync<JsonElement>()).GetProperty("id").GetGuid();
        var fromCaregiver = (await (await SendVoice(caregiver, familyId)).Content.ReadFromJsonAsync<JsonElement>()).GetProperty("id").GetGuid();

        var res = await caregiver.PostAsync($"/api/v1/families/{familyId}/chats/family/messages/{fromParent}/transcript", null);
        res.StatusCode.Should().Be(HttpStatusCode.Forbidden, "a caregiver may not send a parent's voice to the AI service");
        (await Code(res)).Should().Be("message.transcribe_not_allowed");

        (await caregiver.PostAsync($"/api/v1/families/{familyId}/chats/family/messages/{fromCaregiver}/transcript", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        (await parent.PostAsync($"/api/v1/families/{familyId}/chats/family/messages/{fromParent}/transcript", null)).StatusCode.Should().Be(HttpStatusCode.OK);

        (await parent.GetFromJsonAsync<PlusEntitlementBody>($"/api/v1/families/{familyId}/entitlements"))!.Usage.AssistantThisWeek.Should().Be(2);
    }
}
