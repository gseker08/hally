using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using Google.Apis.Auth.OAuth2;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Hally.Api.Features.Notifications;

public class PushOptions
{
    public const string Section = "Push";

    /// <summary>Firebase project id. Empty = pushes are only logged (development, tests, before Firebase is set up).</summary>
    public string FcmProjectId { get; set; } = string.Empty;

    /// <summary>Service account JSON (secret: set via environment, never commit).</summary>
    public string FcmServiceAccountJson { get; set; } = string.Empty;
}

/// <param name="Silent">Data only on both platforms, nothing shown (e.g. "the call ended, stop ringing").</param>
/// <param name="AppDrawsOnAndroid">Sent to Android as data only (title and body in <c>data</c>), so the app draws the
/// notification itself, with buttons such as "Verdim". iOS still gets a normal alert.</param>
public record PushMessage(string Title, string Body, IReadOnlyDictionary<string, string> Data, bool AppDrawsOnAndroid = false, bool Silent = false);

public interface IPushSender
{
    /// <summary>Sends to each token and returns the tokens the provider reported as no longer valid.</summary>
    Task<IReadOnlyList<string>> SendAsync(IReadOnlyList<string> tokens, PushMessage message, CancellationToken ct);
}

/// <summary>Used until Firebase is configured. Logs that a push would be sent, never the content (it may name children).</summary>
public class LoggingPushSender(ILogger<LoggingPushSender> logger) : IPushSender
{
    public Task<IReadOnlyList<string>> SendAsync(IReadOnlyList<string> tokens, PushMessage message, CancellationToken ct)
    {
        logger.LogInformation("Push (not configured): {Count} device(s), kind {Kind}", tokens.Count, message.Data.GetValueOrDefault("kind"));
        return Task.FromResult<IReadOnlyList<string>>([]);
    }
}

/// <summary>Firebase Cloud Messaging HTTP v1 (covers Android and, through APNs, iOS).</summary>
public class FcmPushSender(HttpClient http, IOptions<PushOptions> options, ILogger<FcmPushSender> logger) : IPushSender
{
    private readonly ITokenAccess _credential = CredentialFactory.FromJson<ServiceAccountCredential>(options.Value.FcmServiceAccountJson).ToGoogleCredential()
        .CreateScoped("https://www.googleapis.com/auth/firebase.messaging").UnderlyingCredential;

    public async Task<IReadOnlyList<string>> SendAsync(IReadOnlyList<string> tokens, PushMessage message, CancellationToken ct)
    {
        var invalid = new List<string>();
        var accessToken = await _credential.GetAccessTokenForRequestAsync(cancellationToken: ct);
        var url = $"https://fcm.googleapis.com/v1/projects/{options.Value.FcmProjectId}/messages:send";
        foreach (var token in tokens)
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, url)
            {
                Content = JsonContent.Create(new { message = BuildMessage(token, message) }),
            };
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", accessToken);
            using var response = await http.SendAsync(request, ct);
            if (response.IsSuccessStatusCode)
            {
                continue;
            }

            var error = await ErrorAsync(response, ct);
            if (IsDeadToken(response.StatusCode, error))
            {
                invalid.Add(token); // the app was removed or the token rotated
            }
            else
            {
                // A message FCM did not like (e.g. a bad APNs payload) says nothing about the phone: keep its token.
                logger.LogWarning("FCM send failed with {Status} {Error} (kind {Kind})", (int)response.StatusCode, error, message.Data.GetValueOrDefault("kind"));
            }
        }

        return invalid;
    }

    /// <summary>Only a token FCM no longer knows is forgotten: 404 UNREGISTERED, or 400 about the registration token
    /// itself. Any other 400 (INVALID_ARGUMENT for the message, e.g. an APNs payload) used to delete a working phone,
    /// which then got no pushes at all, calls included, until the app was opened again.</summary>
    public static bool IsDeadToken(HttpStatusCode status, string? error) =>
        status == HttpStatusCode.NotFound
        || (error ?? "").Contains("UNREGISTERED", StringComparison.Ordinal)
        || (status == HttpStatusCode.BadRequest && (error ?? "").Contains("registration token", StringComparison.OrdinalIgnoreCase));

    /// <summary>"STATUS: message" from FCM's error body (no token or content in it), for the log and <see cref="IsDeadToken"/>.</summary>
    private static async Task<string?> ErrorAsync(HttpResponseMessage response, CancellationToken ct)
    {
        try
        {
            using var doc = System.Text.Json.JsonDocument.Parse(await response.Content.ReadAsStringAsync(ct));
            if (!doc.RootElement.TryGetProperty("error", out var e))
            {
                return null;
            }

            var status = e.TryGetProperty("status", out var s) ? s.GetString() : null;
            var text = e.TryGetProperty("message", out var m) ? m.GetString() : null;
            var code = e.TryGetProperty("details", out var d) && d.ValueKind == System.Text.Json.JsonValueKind.Array
                ? d.EnumerateArray().Select(x => x.TryGetProperty("errorCode", out var c) ? c.GetString() : null).FirstOrDefault(c => c is not null)
                : null;
            return $"{status} {code}: {text}";
        }
        catch (System.Text.Json.JsonException)
        {
            return null;
        }
    }

    /// <summary>iOS action category of the medication reminder: the app registers it with a "Verdim" button.</summary>
    public const string MedicationCategory = "hally.med";

    /// <summary>iOS action category of a child's request: Evet/Hayır buttons.</summary>
    public const string AskCategory = "hally.ask";

    /// <summary>iOS action category of a help call: a "Ben ilgileniyorum" button.</summary>
    public const string HelpCategory = "hally.help";

    /// <summary>iOS action category of "götüren yok": a "Ben alırım" button.</summary>
    public const string RideCategory = "hally.ride";

    /// <summary>iOS action category of a relative's need: a "Ben alırım" button.</summary>
    public const string NeedCategory = "hally.need";

    /// <summary>iPhone category of "Hâlâ okuyor mu?", with "Devam ediyor" and "Bitir" (AppDelegate.swift).</summary>
    public const string StudyCategory = "hally.study";

    /// <summary>The FCM HTTP v1 <c>message</c> object for one device.</summary>
    public static object BuildMessage(string token, PushMessage message)
    {
        if (message.Silent)
        {
            return new Dictionary<string, object>
            {
                ["token"] = token,
                ["data"] = message.Data,
                ["android"] = new { priority = "HIGH" },
                ["apns"] = new
                {
                    headers = new Dictionary<string, string> { ["apns-push-type"] = "background", ["apns-priority"] = "5" },
                    payload = new Dictionary<string, object> { ["aps"] = new Dictionary<string, object> { ["content-available"] = 1 } },
                },
            };
        }

        var apns = Apns(message);
        if (!message.AppDrawsOnAndroid)
        {
            // Android: the app's sound channels ("reminders", "messages"); iPhone: the default sound. Without them a
            // push landed on FCM's quiet fallback channel on Android and played no sound on iPhone.
            return new Dictionary<string, object>
            {
                ["token"] = token,
                ["notification"] = new { title = message.Title, body = message.Body },
                ["data"] = message.Data,
                ["android"] = new
                {
                    priority = "HIGH",
                    notification = new { channel_id = AndroidChannel(message), sound = "default" },
                },
                ["apns"] = apns ?? new { payload = new { aps = Aps(message, category: null) } },
            };
        }

        var data = new Dictionary<string, string>(message.Data) { ["title"] = message.Title, ["body"] = message.Body };
        return new Dictionary<string, object>
        {
            ["token"] = token,
            ["data"] = data,
            ["android"] = new { priority = "HIGH" },
            ["apns"] = apns ?? new { payload = new { aps = Aps(message, category: null) } },
        };
    }

    /// <summary>Chat messages ring on "Mesajlar", everything else on "Hatırlatmalar" (the app creates both).</summary>
    public static string AndroidChannel(PushMessage message) =>
        message.Data.GetValueOrDefault("kind") is "Message" ? "messages" : "reminders";

    private static object Aps(PushMessage message, string? category) => category is null
        ? new { alert = new { title = message.Title, body = message.Body }, sound = "default" }
        : new { alert = new { title = message.Title, body = message.Body }, sound = "default", category };

    /// <summary>iPhone extras for medication pushes: the reminder gets the "Verdim" button, and "given" replaces the
    /// reminder on the lock screen (same collapse id), so a dose the other parent gave does not stay open.</summary>
    private static object? Apns(PushMessage message)
    {
        if (message.Data.GetValueOrDefault("kind") is "CallMissed" or "ChildScreen")
        {
            // Also wakes the app (content-available), so an iPhone stops ringing on its call screen (CallKit) at once,
            // and a child's iPad applies the new limit or closed app without opening Hally.
            return new
            {
                payload = new Dictionary<string, object>
                {
                    ["aps"] = new Dictionary<string, object>
                    {
                        ["alert"] = new { title = message.Title, body = message.Body },
                        ["sound"] = "default",
                        ["content-available"] = 1,
                    },
                },
            };
        }

        if (message.Data.TryGetValue("askId", out var askId))
        {
            // The answer replaces the request on the other parent's lock screen.
            var askKind = message.Data.GetValueOrDefault("kind");
            return new
            {
                headers = new Dictionary<string, string> { ["apns-collapse-id"] = $"ask-{askId}" },
                payload = new { aps = Aps(message, askKind == "ChildAsk" ? AskCategory : null) },
            };
        }

        if (message.Data.TryGetValue("helpId", out var helpId))
        {
            // Breaks through Focus as time sensitive; "handled" replaces the call on the lock screen.
            var help = message.Data.GetValueOrDefault("kind") == "HelpCall";
            var aps = new Dictionary<string, object>
            {
                ["alert"] = new { title = message.Title, body = message.Body },
                ["sound"] = "default",
                ["interruption-level"] = help ? "time-sensitive" : "active",
                ["relevance-score"] = help ? 1.0 : 0.5,
            };
            if (help)
            {
                aps["category"] = HelpCategory;
            }

            return new
            {
                headers = new Dictionary<string, string> { ["apns-collapse-id"] = $"help-{helpId}", ["apns-priority"] = "10" },
                payload = new Dictionary<string, object> { ["aps"] = aps },
            };
        }

        if (message.Data.TryGetValue("studyChildId", out var studyChildId))
        {
            // "Sayaç durdu" replaces the unanswered "Hâlâ okuyor mu?" on the lock screen.
            var studyKind = message.Data.GetValueOrDefault("kind");
            return new
            {
                headers = new Dictionary<string, string> { ["apns-collapse-id"] = $"study-{studyChildId}" },
                payload = new { aps = Aps(message, studyKind == "StudyCheckIn" ? StudyCategory : null) },
            };
        }

        if (message.Data.TryGetValue("shoppingItemId", out var shoppingItemId))
        {
            // "Mert alıyor" replaces the open "Dede ekledi, kim alacak?" on the lock screen.
            var needKind = message.Data.GetValueOrDefault("kind");
            return new
            {
                headers = new Dictionary<string, string> { ["apns-collapse-id"] = $"need-{shoppingItemId}" },
                payload = new { aps = Aps(message, needKind is "ElderNeedAdded" or "ElderNeedOpen" ? NeedCategory : null) },
            };
        }

        if (message.Data.TryGetValue("rideEventId", out var rideEventId))
        {
            var rideKind = message.Data.GetValueOrDefault("kind");
            return new
            {
                headers = new Dictionary<string, string> { ["apns-collapse-id"] = $"ride-{rideEventId}" },
                payload = new { aps = Aps(message, rideKind == "RideMissing" ? RideCategory : null) },
            };
        }

        if (!message.Data.TryGetValue("medicationId", out var medicationId))
        {
            return null;
        }

        var kind = message.Data.GetValueOrDefault("kind");
        if (kind is not ("MedicationDue" or "MedicationGiven"))
        {
            return null;
        }

        return new
        {
            headers = new Dictionary<string, string> { ["apns-collapse-id"] = $"med-{medicationId}" },
            payload = new { aps = Aps(message, kind == "MedicationDue" ? MedicationCategory : null) },
        };
    }
}
