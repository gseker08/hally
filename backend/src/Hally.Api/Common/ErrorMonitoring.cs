using Sentry;
using Sentry.Serilog;

namespace Hally.Api.Common;

/// <summary>Sentry error monitoring, on only when <c>Sentry:Dsn</c> is set. Events never carry PII:
/// no request bodies, cookies or auth headers, no user identity, and link tokens in URLs are masked.</summary>
public static class ErrorMonitoring
{
    public static void AddHallyErrorMonitoring(this WebApplicationBuilder builder)
    {
        var dsn = builder.Configuration["Sentry:Dsn"];
        if (string.IsNullOrWhiteSpace(dsn))
        {
            return;
        }

        builder.WebHost.UseSentry(o =>
        {
            o.Dsn = dsn;
            o.Environment = builder.Configuration["Sentry:Environment"] ?? builder.Environment.EnvironmentName.ToLowerInvariant();
            o.Release = builder.Configuration["Sentry:Release"];
            o.SendDefaultPii = false;
            o.MaxRequestBodySize = Sentry.Extensibility.RequestSize.None;
            o.TracesSampleRate = builder.Configuration.GetValue("Sentry:TracesSampleRate", 0.1);
            o.MinimumEventLevel = LogLevel.Error;
            o.SetBeforeSend(Scrub);
            o.SetBeforeSendTransaction(ScrubTransaction);
            o.SetBeforeBreadcrumb(ScrubBreadcrumb);
            o.UseSerilog(); // LogContext properties on events from the first one
        });
    }

    /// <summary>Strips anything personal before an event leaves the server.</summary>
    public static SentryEvent Scrub(SentryEvent e, SentryHint _)
    {
        e.User = new SentryUser();
        ScrubRequest(e.Request);
        if (e.Message is { } message)
        {
            e.Message = new SentryMessage { Formatted = LogScrubber.Mask(message.Formatted ?? message.Message) };
        }

        return e;
    }

    public static SentryTransaction ScrubTransaction(SentryTransaction t, SentryHint _)
    {
        t.User = new SentryUser();
        ScrubRequest(t.Request);
        return t;
    }

    /// <summary>Outgoing HTTP calls are breadcrumbs too: their query strings can hold coordinates (weather) or keys,
    /// so only the scheme, host and masked path are kept.</summary>
    public static Breadcrumb? ScrubBreadcrumb(Breadcrumb b, SentryHint _)
    {
        var data = b.Data?.ToDictionary(kv => kv.Key, kv => kv.Key == "url" ? StripQuery(kv.Value) : LogScrubber.Mask(kv.Value));
        return new Breadcrumb(LogScrubber.Mask(b.Message), b.Type!, data, b.Category, b.Level);
    }

    private static void ScrubRequest(SentryRequest request)
    {
        request.Data = null;
        request.Cookies = null;
        request.QueryString = null;
        foreach (var header in request.Headers.Keys.Where(k => !SafeHeaders.Contains(k)).ToList())
        {
            request.Headers.Remove(header);
        }

        if (request.Url is { } url)
        {
            request.Url = StripQuery(url);
        }
    }

    private static string StripQuery(string url)
    {
        var cut = url.IndexOfAny(['?', '#']);
        return MaskTokens(cut < 0 ? url : url[..cut]);
    }

    /// <summary>Helper links (/s/{token}), invitations (/i/{token}, /invitations/{token}) and calendar feeds
    /// (/ics/{token}.ics) carry secrets in the path.</summary>
    public static string MaskTokens(string url) => LogScrubber.MaskTokens(url);

    private static readonly HashSet<string> SafeHeaders = new(StringComparer.OrdinalIgnoreCase) { "User-Agent", "Accept", "Accept-Language", "Content-Type" };
}
