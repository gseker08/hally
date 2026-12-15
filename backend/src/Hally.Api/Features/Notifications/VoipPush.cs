using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Hally.Api.Features.Notifications;

/// <summary>Apple Push Notification service, used directly (not through FCM) for VoIP pushes: FCM cannot send them.
/// The same .p8 key that Firebase uses for normal iPhone pushes works here.</summary>
public class ApnsOptions
{
    public const string Section = "Apns";

    /// <summary>Key ID of the APNs auth key (.p8) in the Apple developer account. Empty = VoIP pushes are only logged.</summary>
    public string KeyId { get; set; } = string.Empty;

    /// <summary>Apple developer Team ID.</summary>
    public string TeamId { get; set; } = string.Empty;

    /// <summary>The .p8 file's content (secret): the PEM text, or that text base64-encoded on one line (easier in .env).</summary>
    public string PrivateKey { get; set; } = string.Empty;

    /// <summary>The app's bundle id; VoIP pushes go to the topic "{BundleId}.voip".</summary>
    public string BundleId { get; set; } = "app.hally";

    /// <summary>true only for builds installed from Xcode (development APNs). TestFlight and App Store use production.</summary>
    public bool Sandbox { get; set; }

    public bool Configured => KeyId.Length > 0 && TeamId.Length > 0 && PrivateKey.Length > 0;
}

/// <summary>An incoming call for an iPhone's CallKit screen. iOS requires every VoIP push to show a call, so only
/// calls that ring are sent this way; "the call ended" still goes through the normal push.</summary>
public record VoipCall(Guid CallId, Guid FamilyId, string Title, string CallerName, bool Video, string CallKind, string CallerIdentity);

/// <param name="Invalid">Tokens Apple reported as no longer valid (forget them).</param>
/// <param name="Undelivered">Every token Apple did not accept, the invalid ones included: those phones get the call
/// through the normal push instead, so a broken key or token never leaves a call silent.</param>
public record VoipSendResult(IReadOnlyList<string> Invalid, IReadOnlyList<string> Undelivered)
{
    public static readonly VoipSendResult None = new([], []);
}

public interface IVoipPushSender
{
    /// <summary>false until the APNs key is set: iPhones then get calls through the normal push.</summary>
    bool Configured { get; }

    /// <summary>Sends to each VoIP token; says which tokens are dead and which phones did not get the call.</summary>
    Task<VoipSendResult> SendAsync(IReadOnlyList<string> tokens, VoipCall call, CancellationToken ct);
}

/// <summary>Used until the APNs key is set. Logs that a VoIP push would be sent, never who is calling.</summary>
public class LoggingVoipPushSender(ILogger<LoggingVoipPushSender> logger) : IVoipPushSender
{
    public bool Configured => false;

    public Task<VoipSendResult> SendAsync(IReadOnlyList<string> tokens, VoipCall call, CancellationToken ct)
    {
        logger.LogInformation("VoIP push (not configured): {Count} device(s)", tokens.Count);
        return Task.FromResult(new VoipSendResult([], tokens));
    }
}

/// <summary>APNs HTTP/2 with a token (JWT, ES256) signed by the .p8 key. Apple accepts a token for up to an hour and
/// rejects new ones more often than every 20 minutes, so one is kept for 40 minutes.</summary>
public class ApnsVoipPushSender(HttpClient http, IOptions<ApnsOptions> options, TimeProvider clock, ILogger<ApnsVoipPushSender> logger) : IVoipPushSender
{
    private static readonly SemaphoreSlim Lock = new(1, 1);
    private static (string Jwt, DateTimeOffset At)? _cached;

    public bool Configured => true;

    /// <summary>A call rings for 45 s; a push Apple could not deliver by then is dropped instead of ringing late.</summary>
    public static readonly TimeSpan RingFor = TimeSpan.FromSeconds(45);

    public async Task<VoipSendResult> SendAsync(IReadOnlyList<string> tokens, VoipCall call, CancellationToken ct)
    {
        var o = options.Value;
        var host = o.Sandbox ? "https://api.sandbox.push.apple.com" : "https://api.push.apple.com";
        string jwt;
        try
        {
            jwt = await JwtAsync(o);
        }
        catch (Exception ex) when (ex is CryptographicException or FormatException or ArgumentException)
        {
            // A key that cannot be read (wrong paste, missing line breaks): the phones still ring through the normal push.
            logger.LogError(ex, "APNs key (APNS_PRIVATE_KEY) cannot be read; calls fall back to the normal push");
            return new VoipSendResult([], tokens);
        }

        var now = clock.GetUtcNow();
        var invalid = new List<string>();
        var undelivered = new List<string>();
        foreach (var token in tokens)
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, $"{host}/3/device/{token}")
            {
                Version = HttpVersion.Version20,
                VersionPolicy = HttpVersionPolicy.RequestVersionExact,
                Content = JsonContent.Create(Payload(call)),
            };
            request.Headers.Authorization = new AuthenticationHeaderValue("bearer", jwt);
            request.Headers.Add("apns-topic", $"{o.BundleId}.voip");
            request.Headers.Add("apns-push-type", "voip");
            request.Headers.Add("apns-priority", "10");
            request.Headers.Add("apns-expiration", (now + RingFor).ToUnixTimeSeconds().ToString());
            request.Headers.Add("apns-collapse-id", $"call-{call.CallId:N}");
            try
            {
                using var response = await http.SendAsync(request, ct);
                if (response.IsSuccessStatusCode)
                {
                    continue;
                }

                var reason = await ReasonAsync(response, ct);
                undelivered.Add(token);
                if (response.StatusCode == HttpStatusCode.Gone || reason is "BadDeviceToken" or "Unregistered" or "DeviceTokenNotForTopic")
                {
                    // BadDeviceToken also means a sandbox token (app from Xcode) sent to production APNs: see ApnsOptions.Sandbox.
                    logger.LogWarning("APNs VoIP token rejected ({Reason}); falling back to the normal push", reason);
                    invalid.Add(token);
                }
                else
                {
                    logger.LogWarning("APNs VoIP send failed with {Status} {Reason}; falling back to the normal push", (int)response.StatusCode, reason);
                }
            }
            catch (HttpRequestException ex)
            {
                undelivered.Add(token);
                logger.LogWarning(ex, "APNs VoIP send failed; falling back to the normal push");
            }
        }

        return new VoipSendResult(invalid, undelivered);
    }

    /// <summary>The VoIP push body. The app reads these keys in AppDelegate (CallKitBridge.swift) to show the call.</summary>
    public static Dictionary<string, object> Payload(VoipCall call) => new()
    {
        ["aps"] = new Dictionary<string, object>(),
        ["kind"] = "CallIncoming",
        ["callId"] = call.CallId.ToString(),
        ["familyId"] = call.FamilyId.ToString(),
        ["title"] = call.Title,
        ["callerName"] = call.CallerName,
        ["callerIdentity"] = call.CallerIdentity,
        ["callKind"] = call.CallKind,
        ["video"] = call.Video ? "1" : "0",
    };

    private static async Task<string?> ReasonAsync(HttpResponseMessage response, CancellationToken ct)
    {
        try
        {
            using var doc = JsonDocument.Parse(await response.Content.ReadAsStringAsync(ct));
            return doc.RootElement.TryGetProperty("reason", out var r) ? r.GetString() : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private async Task<string> JwtAsync(ApnsOptions o)
    {
        await Lock.WaitAsync();
        try
        {
            var now = clock.GetUtcNow();
            if (_cached is { } c && now - c.At < TimeSpan.FromMinutes(40) && now >= c.At)
            {
                return c.Jwt;
            }

            var jwt = CreateJwt(o.KeyId, o.TeamId, o.PrivateKey, now);
            _cached = (jwt, now);
            return jwt;
        }
        finally
        {
            Lock.Release();
        }
    }

    /// <summary>The APNs provider token: header {alg ES256, kid}, claims {iss team, iat}, signed with the .p8 key.</summary>
    public static string CreateJwt(string keyId, string teamId, string privateKey, DateTimeOffset now)
    {
        using var key = ECDsa.Create();
        key.ImportFromPem(Pem(privateKey));
        var header = Base64Url(JsonSerializer.SerializeToUtf8Bytes(new { alg = "ES256", kid = keyId.Trim() }));
        var claims = Base64Url(JsonSerializer.SerializeToUtf8Bytes(new { iss = teamId.Trim(), iat = now.ToUnixTimeSeconds() }));
        var signed = $"{header}.{claims}";
        // JWT wants the raw r||s form, which is .NET's default (IEEE P1363) for ECDsa.SignData.
        var signature = key.SignData(Encoding.ASCII.GetBytes(signed), HashAlgorithmName.SHA256);
        return $"{signed}.{Base64Url(signature)}";
    }

    /// <summary>Accepts the .p8 text as is, or base64 of it (one line in .env); \n escapes become new lines.</summary>
    public static string Pem(string value)
    {
        var text = value.Trim().Replace("\\n", "\n");
        if (text.Contains("-----BEGIN", StringComparison.Ordinal))
        {
            return text;
        }

        return Encoding.UTF8.GetString(Convert.FromBase64String(text));
    }

    private static string Base64Url(byte[] bytes) => Convert.ToBase64String(bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_');
}
