using System.Threading.RateLimiting;
using Hally.Api.Features.ChildMode;
using Microsoft.AspNetCore.RateLimiting;

namespace Hally.Api.Common;

/// <summary>
/// Flood protection for the whole API (docs/security.md). Every request passes a token bucket:
/// a signed-in person's requests count against that person (their JWT is already validated, so the key cannot be
/// forged), everything else against the client address (an IPv6 /64 counts as one address). Mobile operators put
/// many phones behind one address, so the per-address bucket is generous; it stops scripts, not families.
/// Sign-in and token refresh have their own, tighter per-address limit.
/// </summary>
public static class RateLimits
{
    public const string AuthPolicy = "auth";

    public static void AddHallyLimits(this RateLimiterOptions o, IConfiguration config)
    {
        var enabled = config.GetValue("RateLimit:Enabled", true);
        var userPerMinute = config.GetValue("RateLimit:UserPerMinute", 600);
        var addressPerMinute = config.GetValue("RateLimit:AddressPerMinute", 300);
        var authPerMinute = config.GetValue("RateLimit:AuthPerMinute", 30);

        o.OnRejected = (ctx, _) =>
        {
            if (ctx.Lease.TryGetMetadata(MetadataName.RetryAfter, out var retry))
            {
                ctx.HttpContext.Response.Headers.RetryAfter = ((int)Math.Ceiling(retry.TotalSeconds)).ToString();
            }

            return ValueTask.CompletedTask;
        };

        o.GlobalLimiter = PartitionedRateLimiter.Create<HttpContext, string>(ctx =>
        {
            if (!enabled || ctx.Request.Path.StartsWithSegments("/health"))
            {
                return RateLimitPartition.GetNoLimiter("none");
            }

            var user = ctx.User.Identity?.IsAuthenticated == true ? ctx.User.FindFirst("sub")?.Value : null;
            return user is not null
                ? Bucket($"u:{user}", userPerMinute)
                : Bucket($"a:{PairGuard.ClientKey(ctx.Connection.RemoteIpAddress)}", addressPerMinute);
        });

        o.AddPolicy(AuthPolicy, ctx => enabled
            ? Bucket(PairGuard.ClientKey(ctx.Connection.RemoteIpAddress), authPerMinute)
            : RateLimitPartition.GetNoLimiter("none"));
    }

    /// <summary>Allows short bursts up to the per-minute amount, refilled evenly every 10 seconds.</summary>
    private static RateLimitPartition<string> Bucket(string key, int perMinute) =>
        RateLimitPartition.GetTokenBucketLimiter(key, _ => new TokenBucketRateLimiterOptions
        {
            TokenLimit = Math.Max(1, perMinute),
            TokensPerPeriod = Math.Max(1, perMinute / 6),
            ReplenishmentPeriod = TimeSpan.FromSeconds(10),
            QueueLimit = 0,
            AutoReplenishment = true,
        });
}
