using System.Security.Cryptography;
using System.Text;
using Microsoft.Extensions.Options;
using Microsoft.IdentityModel.JsonWebTokens;
using Microsoft.IdentityModel.Tokens;

namespace Hally.Api.Features.Calls;

public class CallOptions
{
    public const string Section = "Calls";

    /// <summary>Where apps connect, e.g. <c>wss://rtc.example.com</c>. Empty = calls are off (503 <c>call.unavailable</c>).</summary>
    public string LiveKitUrl { get; set; } = string.Empty;

    /// <summary>LiveKit API key and secret (the <c>keys:</c> pair in livekit.yaml). The secret signs room tokens and
    /// webhooks; it must be at least 32 characters.</summary>
    public string ApiKey { get; set; } = string.Empty;

    public string ApiSecret { get; set; } = string.Empty;

    public bool Configured => LiveKitUrl.Length > 0 && ApiKey.Length > 0 && ApiSecret.Length >= 32;
}

/// <summary>503 <c>call.unavailable</c>: the media server is not set up on this API.</summary>
public class CallsUnavailableException() : Exception("Calls are not set up on this server.");

/// <summary>Room tokens for the LiveKit media server and the check on its webhooks. A token lets one person into one
/// room for a short while; the server never sees or stores the audio or video.</summary>
public class LiveKitTokens(IOptions<CallOptions> options, TimeProvider clock)
{
    /// <summary>A room token only has to be good for joining: once in, the media server hands the app fresh tokens for
    /// reconnects. Short, so a token copied off a phone (or kept by someone who left) cannot open the room later.</summary>
    public static readonly TimeSpan TokenLifetime = TimeSpan.FromMinutes(10);

    private readonly JsonWebTokenHandler _handler = new() { SetDefaultTimesOnTokenCreation = false };

    public CallOptions Options => options.Value;

    public string Create(string identity, string name, string room)
    {
        var o = options.Value;
        if (!o.Configured)
        {
            throw new CallsUnavailableException();
        }

        var now = clock.GetUtcNow().UtcDateTime;
        return _handler.CreateToken(new SecurityTokenDescriptor
        {
            Issuer = o.ApiKey,
            NotBefore = now.AddSeconds(-10),
            IssuedAt = now,
            Expires = now + TokenLifetime,
            SigningCredentials = new SigningCredentials(Key(o), SecurityAlgorithms.HmacSha256),
            Claims = new Dictionary<string, object>
            {
                ["sub"] = identity,
                ["name"] = name,
                ["video"] = new Dictionary<string, object>
                {
                    ["roomJoin"] = true,
                    ["room"] = room,
                    ["canPublish"] = true,
                    ["canSubscribe"] = true,
                    ["canPublishData"] = true,
                },
            },
        });
    }

    /// <summary>LiveKit signs each webhook with a JWT (issuer = API key) whose <c>sha256</c> claim is the base64
    /// SHA-256 of the body.</summary>
    public async Task<bool> VerifyWebhookAsync(string? authorization, string body)
    {
        var o = options.Value;
        if (!o.Configured || string.IsNullOrWhiteSpace(authorization))
        {
            return false;
        }

        var token = authorization.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase) ? authorization[7..] : authorization;
        var result = await _handler.ValidateTokenAsync(token, new TokenValidationParameters
        {
            ValidIssuer = o.ApiKey,
            ValidateAudience = false,
            IssuerSigningKey = Key(o),
            ClockSkew = TimeSpan.FromMinutes(1),
            LifetimeValidator = (nb, exp, _, _) => exp is null || exp > clock.GetUtcNow().UtcDateTime.AddMinutes(-1),
        });
        if (!result.IsValid || result.ClaimsIdentity.FindFirst("sha256")?.Value is not { } expected)
        {
            return false;
        }

        var actual = Convert.ToBase64String(SHA256.HashData(Encoding.UTF8.GetBytes(body)));
        return CryptographicOperations.FixedTimeEquals(Encoding.ASCII.GetBytes(actual), Encoding.ASCII.GetBytes(expected));
    }

    private static SymmetricSecurityKey Key(CallOptions o) => new(Encoding.UTF8.GetBytes(o.ApiSecret));
}
