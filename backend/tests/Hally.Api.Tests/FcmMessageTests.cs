using System.Text.Json;
using FluentAssertions;
using Hally.Api.Features.Notifications;

namespace Hally.Api.Tests;

public class FcmMessageTests
{
    private static JsonElement Build(bool appDraws) => JsonSerializer.SerializeToElement(FcmPushSender.BuildMessage("tok",
        new PushMessage("Ela: Ateş şurubu zamanı", "Son doz: 14:05", new Dictionary<string, string> { ["kind"] = "MedicationDue" }, appDraws)));

    [Fact]
    public void A_normal_push_carries_a_notification_for_every_platform()
    {
        var m = Build(appDraws: false);
        m.GetProperty("notification").GetProperty("title").GetString().Should().Be("Ela: Ateş şurubu zamanı");
        m.GetProperty("data").GetProperty("kind").GetString().Should().Be("MedicationDue");
        m.GetProperty("android").GetProperty("notification").GetProperty("channel_id").GetString().Should().Be("reminders");
        m.GetProperty("android").GetProperty("notification").GetProperty("sound").GetString().Should().Be("default");
        m.GetProperty("apns").GetProperty("payload").GetProperty("aps").GetProperty("sound").GetString().Should().Be("default");
    }

    [Fact]
    public void A_missed_call_also_wakes_an_iphone_so_its_call_screen_stops_ringing()
    {
        var m = JsonSerializer.SerializeToElement(FcmPushSender.BuildMessage("tok",
            new PushMessage("Murat", "Cevapsız görüntülü arama", new Dictionary<string, string> { ["kind"] = "CallMissed", ["callId"] = "c1" })));
        var aps = m.GetProperty("apns").GetProperty("payload").GetProperty("aps");
        aps.GetProperty("content-available").GetInt32().Should().Be(1);
        aps.GetProperty("alert").GetProperty("title").GetString().Should().Be("Murat");
        m.GetProperty("data").GetProperty("callId").GetString().Should().Be("c1");
    }

    [Fact]
    public void A_changed_limit_or_app_wakes_the_childs_ipad()
    {
        var m = JsonSerializer.SerializeToElement(FcmPushSender.BuildMessage("tok",
            new PushMessage("YouTube kapandı", "b", new Dictionary<string, string> { ["kind"] = "ChildScreen" })));
        var aps = m.GetProperty("apns").GetProperty("payload").GetProperty("aps");
        aps.GetProperty("content-available").GetInt32().Should().Be(1);
        aps.GetProperty("sound").GetString().Should().Be("default");
    }

    [Fact]
    public void Chat_messages_ring_on_the_messages_channel()
    {
        var m = JsonSerializer.SerializeToElement(FcmPushSender.BuildMessage("tok",
            new PushMessage("Güler", "Geliyorum", new Dictionary<string, string> { ["kind"] = "Message", ["chatKey"] = "family" })));
        m.GetProperty("android").GetProperty("notification").GetProperty("channel_id").GetString().Should().Be("messages");
    }

    [Fact]
    public void An_app_drawn_push_is_data_only_on_Android_and_an_alert_on_iOS()
    {
        var m = Build(appDraws: true);
        m.TryGetProperty("notification", out _).Should().BeFalse("Android would draw it itself, without the app's buttons");
        m.GetProperty("data").GetProperty("title").GetString().Should().Be("Ela: Ateş şurubu zamanı");
        m.GetProperty("data").GetProperty("body").GetString().Should().Be("Son doz: 14:05");
        m.GetProperty("android").GetProperty("priority").GetString().Should().Be("HIGH");
        m.GetProperty("apns").GetProperty("payload").GetProperty("aps").GetProperty("alert").GetProperty("body").GetString().Should().Be("Son doz: 14:05");
    }

    [Fact]
    public void Medication_pushes_carry_the_Verdim_category_and_replace_each_other_on_iOS()
    {
        static JsonElement Med(string kind, bool appDraws) => JsonSerializer.SerializeToElement(FcmPushSender.BuildMessage("tok",
            new PushMessage("t", "b", new Dictionary<string, string> { ["kind"] = kind, ["familyId"] = "f", ["medicationId"] = "m1" }, appDraws)));

        var due = Med("MedicationDue", appDraws: true).GetProperty("apns");
        due.GetProperty("headers").GetProperty("apns-collapse-id").GetString().Should().Be("med-m1");
        due.GetProperty("payload").GetProperty("aps").GetProperty("category").GetString().Should().Be(FcmPushSender.MedicationCategory);

        var given = Med("MedicationGiven", appDraws: false).GetProperty("apns");
        given.GetProperty("headers").GetProperty("apns-collapse-id").GetString().Should().Be("med-m1");
        given.GetProperty("payload").GetProperty("aps").TryGetProperty("category", out _).Should().BeFalse();
    }

    [Fact]
    public void Child_requests_carry_Evet_Hayir_and_the_answer_replaces_them_on_iOS()
    {
        static JsonElement Ask(string kind, bool appDraws) => JsonSerializer.SerializeToElement(FcmPushSender.BuildMessage("tok",
            new PushMessage("t", "b", new Dictionary<string, string> { ["kind"] = kind, ["familyId"] = "f", ["askId"] = "a1" }, appDraws)));

        var ask = Ask("ChildAsk", appDraws: true);
        ask.TryGetProperty("notification", out _).Should().BeFalse("the app draws it with Evet/Hayır on Android");
        ask.GetProperty("data").GetProperty("title").GetString().Should().Be("t");
        ask.GetProperty("apns").GetProperty("headers").GetProperty("apns-collapse-id").GetString().Should().Be("ask-a1");
        ask.GetProperty("apns").GetProperty("payload").GetProperty("aps").GetProperty("category").GetString().Should().Be(FcmPushSender.AskCategory);

        var answered = Ask("ChildAskAnswered", appDraws: false).GetProperty("apns");
        answered.GetProperty("headers").GetProperty("apns-collapse-id").GetString().Should().Be("ask-a1");
        answered.GetProperty("payload").GetProperty("aps").TryGetProperty("category", out _).Should().BeFalse();
    }

    [Fact]
    public void A_missing_ride_carries_Ben_alirim_and_the_claim_replaces_it_on_iOS()
    {
        static JsonElement Ride(string kind, bool appDraws) => JsonSerializer.SerializeToElement(FcmPushSender.BuildMessage("tok",
            new PushMessage("t", "b", new Dictionary<string, string> { ["kind"] = kind, ["familyId"] = "f", ["rideEventId"] = "e1" }, appDraws)));

        var missing = Ride("RideMissing", appDraws: true);
        missing.TryGetProperty("notification", out _).Should().BeFalse("the app draws it with Ben alırım on Android");
        missing.GetProperty("apns").GetProperty("headers").GetProperty("apns-collapse-id").GetString().Should().Be("ride-e1");
        missing.GetProperty("apns").GetProperty("payload").GetProperty("aps").GetProperty("category").GetString().Should().Be(FcmPushSender.RideCategory);

        var claimed = Ride("RideClaimed", appDraws: false).GetProperty("apns");
        claimed.GetProperty("payload").GetProperty("aps").TryGetProperty("category", out _).Should().BeFalse();
    }

    [Theory]
    [InlineData(404, "NOT_FOUND UNREGISTERED: Requested entity was not found.", true)]
    [InlineData(400, "INVALID_ARGUMENT INVALID_ARGUMENT: The registration token is not a valid FCM registration token", true)]
    [InlineData(400, "INVALID_ARGUMENT INVALID_ARGUMENT: Invalid value at 'message.apns.payload'", false)]
    [InlineData(400, null, false)]
    [InlineData(401, "UNAUTHENTICATED THIRD_PARTY_AUTH_ERROR: Auth error from APNS", false)]
    [InlineData(500, null, false)]
    public void Only_a_token_fcm_no_longer_knows_is_forgotten(int status, string? error, bool dead) =>
        FcmPushSender.IsDeadToken((System.Net.HttpStatusCode)status, error).Should().Be(dead);
}
