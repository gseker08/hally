using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Api.Features.Messages;

namespace Hally.Api.Tests;

public record VoiceMessageBody(Guid Id, Guid? SenderUserId, Guid? SenderChildId, string Body, bool HasPhoto, int? VoiceDurationMs, string? VoiceWaveform,
    string? VoiceTranscript = null);
public record TranscriptBody(Guid MessageId, string Text);

[Collection(ApiCollection.Name)]
public class VoiceMessageTests(HallyApiFactory api)
{
    // An M4A header ("ftyp" + "M4A " brand) plus some bytes; the server only checks the signature.
    private static readonly byte[] M4a = [0, 0, 0, 0x20, (byte)'f', (byte)'t', (byte)'y', (byte)'p', (byte)'M', (byte)'4', (byte)'A', (byte)' ', 0, 0, 2, 0, 9, 8, 7];

    private record Adult(HttpClient Client, Guid UserId);

    private async Task<(Guid FamilyId, Adult Ayse, Adult Mehmet)> Family()
    {
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe Yılmaz");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Aile", timeZoneId = "Etc/GMT" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        await owner.PutAsJsonAsync($"/api/v1/families/{family.Id}/call-settings", new { caregiverCanCallChildren = false, childQuietHours = false });
        var invite = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/invitations", null)).Content.ReadFromJsonAsync<InvitationBody>())!;
        var client = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Mehmet");
        (await client.PostIdempotentAsync($"/api/v1/invitations/{invite.Token}/accept", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        return (family.Id,
            new Adult(owner, (await owner.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id),
            new Adult(client, (await client.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id));
    }

    private static MultipartFormDataContent Form(byte[] bytes, int durationMs, string? waveform)
    {
        var form = new MultipartFormDataContent();
        var file = new ByteArrayContent(bytes);
        file.Headers.ContentType = new MediaTypeHeaderValue("audio/mp4");
        form.Add(file, "file", "voice.m4a");
        form.Add(new StringContent(durationMs.ToString()), "durationMs");
        if (waveform is not null)
        {
            form.Add(new StringContent(waveform), "waveform");
        }

        return form;
    }

    private static Task<HttpResponseMessage> SendVoice(HttpClient from, Guid familyId, string key, byte[] bytes, int durationMs = 12_400,
        string? waveform = "0135798642")
    {
        var request = new HttpRequestMessage(HttpMethod.Post, $"/api/v1/families/{familyId}/chats/{key}/voice") { Content = Form(bytes, durationMs, waveform) };
        request.Headers.Add("Idempotency-Key", Guid.NewGuid().ToString());
        return from.SendAsync(request);
    }

    [Fact]
    public async Task A_voice_message_is_stored_encrypted_playable_by_the_chat_and_pushed()
    {
        var (familyId, ayse, mehmet) = await Family();
        var token = $"tok-{Guid.NewGuid():N}";
        await mehmet.Client.PutAsJsonAsync("/api/v1/me/devices", new { platform = "android", token });

        var res = await SendVoice(ayse.Client, familyId, "family", M4a, waveform: "01x2345678999999999999999999999999999999999999999999999");
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var sent = (await res.Content.ReadFromJsonAsync<VoiceMessageBody>())!;
        sent.VoiceDurationMs.Should().Be(12_400);
        sent.Body.Should().BeEmpty();
        sent.VoiceWaveform.Should().HaveLength(48).And.StartWith("012345");

        var list = await mehmet.Client.GetFromJsonAsync<List<VoiceMessageBody>>($"/api/v1/families/{familyId}/chats/family/messages");
        list!.Should().ContainSingle().Which.VoiceDurationMs.Should().Be(12_400);

        var audio = await mehmet.Client.GetAsync($"/api/v1/families/{familyId}/chats/family/messages/{sent.Id}/voice");
        audio.StatusCode.Should().Be(HttpStatusCode.OK);
        audio.Content.Headers.ContentType!.MediaType.Should().Be("audio/mp4");
        (await audio.Content.ReadAsByteArrayAsync()).Should().Equal(M4a);

        var files = Directory.GetFiles(Path.Combine(api.StorageRoot, familyId.ToString("N")));
        files.Should().ContainSingle();
        (await File.ReadAllBytesAsync(files[0])).Should().NotContainInOrder(M4a);

        var push = api.Push.Sent.Where(p => p.Token == token).Should().ContainSingle().Subject.Message;
        push.Body.Should().Be("🎤 Sesli mesaj 0:12");

        var stranger = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Yabancı");
        (await stranger.GetAsync($"/api/v1/families/{familyId}/chats/family/messages/{sent.Id}/voice")).StatusCode.Should().Be(HttpStatusCode.Forbidden);
        // A text message has no recording.
        var text = (await (await ayse.Client.PostIdempotentAsync($"/api/v1/families/{familyId}/chats/family/messages", new { body = "Selam" }))
            .Content.ReadFromJsonAsync<VoiceMessageBody>())!;
        text.VoiceDurationMs.Should().BeNull();
        (await mehmet.Client.GetAsync($"/api/v1/families/{familyId}/chats/family/messages/{text.Id}/voice")).StatusCode.Should().Be(HttpStatusCode.NotFound);
    }

    [Fact]
    public async Task Too_long_too_short_or_not_audio_is_refused_and_nothing_is_stored()
    {
        var (familyId, ayse, _) = await Family();
        (await SendVoice(ayse.Client, familyId, "family", M4a, durationMs: 3 * 60 * 1000)).IsSuccessStatusCode.Should().BeFalse();
        (await SendVoice(ayse.Client, familyId, "family", M4a, durationMs: 100)).IsSuccessStatusCode.Should().BeFalse();
        (await SendVoice(ayse.Client, familyId, "family", "<html></html>"u8.ToArray())).IsSuccessStatusCode.Should().BeFalse();
        // A HEIC photo is an MP4 container too, but not a recording.
        byte[] heic = [0, 0, 0, 0x18, (byte)'f', (byte)'t', (byte)'y', (byte)'p', (byte)'h', (byte)'e', (byte)'i', (byte)'c', 0, 0];
        (await SendVoice(ayse.Client, familyId, "family", heic)).IsSuccessStatusCode.Should().BeFalse();
        (await SendVoice(ayse.Client, familyId, "family", new byte[VoiceUpload.MaxBytes + 1])).IsSuccessStatusCode.Should().BeFalse();
        Directory.Exists(Path.Combine(api.StorageRoot, familyId.ToString("N"))).Should().BeFalse();
    }

    [Fact]
    public async Task Deleting_a_voice_message_or_leaving_a_direct_chat_removes_the_recording()
    {
        var (familyId, ayse, mehmet) = await Family();
        var folder = Path.Combine(api.StorageRoot, familyId.ToString("N"));
        var inFamily = (await (await SendVoice(ayse.Client, familyId, "family", M4a)).Content.ReadFromJsonAsync<VoiceMessageBody>())!;
        Directory.GetFiles(folder).Should().ContainSingle();
        (await ayse.Client.DeleteAsync($"/api/v1/families/{familyId}/chats/family/messages/{inFamily.Id}")).StatusCode.Should().Be(HttpStatusCode.NoContent);
        Directory.GetFiles(folder).Should().BeEmpty();

        (await SendVoice(ayse.Client, familyId, mehmet.UserId.ToString(), M4a)).StatusCode.Should().Be(HttpStatusCode.Created);
        Directory.GetFiles(folder).Should().ContainSingle();
        (await mehmet.Client.PostIdempotentAsync($"/api/v1/families/{familyId}/leave", null)).IsSuccessStatusCode.Should().BeTrue();
        Directory.GetFiles(folder).Should().BeEmpty();
    }

    [Fact]
    public async Task A_child_phone_sends_and_plays_voice_messages()
    {
        var (familyId, ayse, _) = await Family();
        var childId = (await (await ayse.Client.PostIdempotentAsync($"/api/v1/families/{familyId}/children", new { firstName = "Deniz" }))
            .Content.ReadFromJsonAsync<ChildBody>())!.Id;
        var code = (await (await ayse.Client.PostAsync($"/api/v1/families/{familyId}/children/{childId}/pairing-code", null))
            .Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code }))
            .Content.ReadFromJsonAsync<PairResultBody>())!;
        var kid = api.CreateClient();
        kid.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        var kidPush = $"kid-{Guid.NewGuid():N}";
        await kid.PutAsJsonAsync("/api/v1/child/push-token", new { token = kidPush });
        var parentPush = $"tok-{Guid.NewGuid():N}";
        await ayse.Client.PutAsJsonAsync("/api/v1/me/devices", new { platform = "android", token = parentPush });

        // Parent → child.
        var toKid = (await (await SendVoice(ayse.Client, familyId, $"child:{childId}", M4a, 5_000)).Content.ReadFromJsonAsync<VoiceMessageBody>())!;
        api.Push.Sent.Where(p => p.Token == kidPush).Should().ContainSingle().Which.Message.Body.Should().Be("🎤 Sesli mesaj 0:05");
        (await kid.GetAsync($"/api/v1/child/chats/{ayse.UserId}/messages/{toKid.Id}/voice")).StatusCode.Should().Be(HttpStatusCode.OK);

        // Child → parent.
        var res = await kid.PostAsync($"/api/v1/child/chats/{ayse.UserId}/voice", Form(M4a, 61_000, "123"));
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var fromKid = (await res.Content.ReadFromJsonAsync<VoiceMessageBody>())!;
        fromKid.SenderChildId.Should().Be(childId);
        api.Push.Sent.Where(p => p.Token == parentPush).Should().ContainSingle().Which.Message.Body.Should().Be("🎤 Sesli mesaj 1:01");
        (await ayse.Client.GetAsync($"/api/v1/families/{familyId}/chats/child:{childId}/messages/{fromKid.Id}/voice")).StatusCode.Should().Be(HttpStatusCode.OK);

        // Removing the child removes the chat recordings from storage.
        var folder = Path.Combine(api.StorageRoot, familyId.ToString("N"));
        Directory.GetFiles(folder).Should().HaveCount(2);
        (await ayse.Client.DeleteAsync($"/api/v1/families/{familyId}/children/{childId}")).IsSuccessStatusCode.Should().BeTrue();
        Directory.GetFiles(folder).Should().BeEmpty();
    }

    [Theory]
    [InlineData(new byte[] { (byte)'O', (byte)'g', (byte)'g', (byte)'S', 0 }, "audio/ogg")]
    [InlineData(new byte[] { 0x1A, 0x45, 0xDF, 0xA3, 0 }, "audio/webm")]
    [InlineData(new byte[] { 0xFF, 0xF1, 0x50 }, "audio/aac")]
    [InlineData(new byte[] { 0xFF, 0xD8, 0xFF }, null)]
    public void Audio_formats_are_recognised_from_their_bytes(byte[] bytes, string? expected) => AudioFormat.Detect(bytes).Should().Be(expected);

    [Fact]
    public async Task A_voice_message_is_turned_into_text_once_and_everyone_in_the_chat_sees_it()
    {
        var (familyId, ayse, mehmet) = await Family();
        var sent = (await (await SendVoice(ayse.Client, familyId, mehmet.UserId.ToString(), M4a)).Content.ReadFromJsonAsync<VoiceMessageBody>())!;
        var before = api.Transcriber.Calls.Count;

        var res = await mehmet.Client.PostAsync($"/api/v1/families/{familyId}/chats/{ayse.UserId}/messages/{sent.Id}/transcript", null);
        res.StatusCode.Should().Be(HttpStatusCode.OK);
        (await res.Content.ReadFromJsonAsync<TranscriptBody>())!.Text.Should().Be(api.Transcriber.Text);
        lock (api.Transcriber.Calls)
        {
            api.Transcriber.Calls.Skip(before).Should().ContainSingle().Which.Should().Be((M4a.Length, "audio/mp4", "tr"));
        }

        // The other side sees the text in the chat, and asking again does not call the provider again.
        var list = await ayse.Client.GetFromJsonAsync<List<VoiceMessageBody>>($"/api/v1/families/{familyId}/chats/{mehmet.UserId}/messages");
        list!.Single().VoiceTranscript.Should().Be(api.Transcriber.Text);
        (await ayse.Client.PostAsync($"/api/v1/families/{familyId}/chats/{mehmet.UserId}/messages/{sent.Id}/transcript", null)).StatusCode.Should().Be(HttpStatusCode.OK);
        api.Transcriber.Calls.Count.Should().Be(before + 1);

        // A text message cannot be transcribed; a stranger reaches nothing.
        var text = (await (await ayse.Client.PostIdempotentAsync($"/api/v1/families/{familyId}/chats/family/messages", new { body = "Selam" }))
            .Content.ReadFromJsonAsync<VoiceMessageBody>())!;
        (await ayse.Client.PostAsync($"/api/v1/families/{familyId}/chats/family/messages/{text.Id}/transcript", null)).StatusCode.Should().Be(HttpStatusCode.NotFound);
        var stranger = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Yabancı");
        (await stranger.PostAsync($"/api/v1/families/{familyId}/chats/family/messages/{sent.Id}/transcript", null)).StatusCode.Should().Be(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task A_relatives_Kolay_mod_phone_hears_messages_at_night_and_its_voice_is_never_sent_to_the_AI_service()
    {
        // A family where it is night now, with the children's quiet hours on.
        var now = api.Clock.GetUtcNow();
        var h = Enumerable.Range(-12, 27).First(x => now.ToOffset(TimeSpan.FromHours(x)).Hour is >= 23 or < 6);
        var zone = h == 0 ? "Etc/GMT" : $"Etc/GMT{(h > 0 ? "-" : "+")}{Math.Abs(h)}";
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Güler Şeker");
        var familyId = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Aile", timeZoneId = zone }))
            .Content.ReadFromJsonAsync<FamilyBody>())!.Id;
        await owner.PutAsJsonAsync($"/api/v1/families/{familyId}/call-settings", new { caregiverCanCallChildren = false, childQuietHours = true });
        var ownerId = (await owner.GetFromJsonAsync<MeBody>("/api/v1/me"))!.Id;

        var elderId = (await (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/children",
            new { firstName = "Ahmet", birthYear = 1946, kind = "Elder", relation = "Father", consent = true })).Content.ReadFromJsonAsync<ChildBody>())!.Id;
        var code = (await (await owner.PostAsync($"/api/v1/families/{familyId}/children/{elderId}/pairing-code", null))
            .Content.ReadFromJsonAsync<PairingCodeBody>())!;
        var paired = (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code }))
            .Content.ReadFromJsonAsync<PairResultBody>())!;
        var easy = api.CreateClient();
        easy.DefaultRequestHeaders.Add("X-Hally-Child", paired.Token);
        var easyPush = $"easy-{Guid.NewGuid():N}";
        await easy.PutAsJsonAsync("/api/v1/child/push-token", new { token = easyPush });

        // A grown-up's phone: the children's night hours don't hold the message back.
        (await SendVoice(owner, familyId, $"child:{elderId}", M4a, 5_000)).StatusCode.Should().Be(HttpStatusCode.Created);
        lock (api.Push.Sent)
        {
            api.Push.Sent.Where(p => p.Token == easyPush).Should().ContainSingle().Which.Message.Data["kind"].Should().Be("ChildMessage");
        }

        // The Kolay mod phone lists the chat with one unread message and answers with its voice.
        var list = (await easy.GetFromJsonAsync<ChildChatListBodyForVoice>("/api/v1/child/chats"))!;
        list.TotalUnread.Should().Be(1);
        api.Clock.Advance(TimeSpan.FromSeconds(1));
        var res = await easy.PostAsync($"/api/v1/child/chats/{ownerId}/voice", Form(M4a, 4_000, "123"));
        res.StatusCode.Should().Be(HttpStatusCode.Created);
        var answer = (await res.Content.ReadFromJsonAsync<VoiceMessageBody>())!;

        // The relative's own voice is never sent to the AI service, not even by a parent.
        var before = api.Transcriber.Calls.Count;
        var t = await owner.PostAsync($"/api/v1/families/{familyId}/chats/child:{elderId}/messages/{answer.Id}/transcript", null);
        t.StatusCode.Should().Be(HttpStatusCode.Forbidden);
        (await t.Content.ReadAsStringAsync()).Should().Contain("message.transcribe_elder");
        api.Transcriber.Calls.Count.Should().Be(before);
    }

    private record ChildChatListBodyForVoice(int TotalUnread);
}
