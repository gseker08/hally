using Sentry;
using Sentry.Serilog;

namespace Hally.Api.Common;

/// <summary>Sentry error monitoring, on only when <c>Sentry:Dsn</c> is set. Only the code error leaves the server: the
/// exception type, stack trace and the log line's template (never its values). No user, family or child ids, no
/// request bodies, cookies, auth headers or query strings, no breadcrumbs (what happened before) and no performance
/// traces; e-mails, phone numbers, link tokens and ids in what is left are masked.</summary>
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
            // No performance traces: their spans carry URLs and ids of the requests.
            o.TracesSampleRate = 0;
            o.MinimumEventLevel = LogLevel.Error;
            o.SetBeforeSend(Scrub);
            o.SetBeforeSendTransaction(ScrubTransaction);
            o.SetBeforeBreadcrumb((_, _) => null); // No breadcrumbs: they describe what the user did before the error.
            o.MaxBreadcrumbs = 0;
            o.UseSerilog(); // LogContext properties on events from the first one
        });
    }

    /// <summary>Keeps only the code error: who, which family and what was typed never leave the server.</summary>
    public static SentryEvent Scrub(SentryEvent e, SentryHint _)
    {
        e.User = new SentryUser();
        e.ServerName = null;
        ScrubRequest(e.Request);
        if (e.Message is { } message)
        {
            // The template ("Push failed for family {FamilyId}"), not the rendered line with its values.
            var text = string.IsNullOrEmpty(message.Message) ? message.Formatted : message.Message;
            e.Message = new SentryMessage { Formatted = LogScrubber.MaskIds(LogScrubber.Mask(text)) };
        }

        foreach (var ex in e.SentryExceptions ?? [])
        {
            if (ex.Value is { } value)
            {
                ex.Value = LogScrubber.MaskIds(LogScrubber.Mask(value));
            }
        }

        // Log properties (UserId, FamilyId, ChildId, ...) arrive as extras and tags; none of them is the error.
        if (e.Extra is IDictionary<string, object?> extra)
        {
            extra.Clear();
        }

        foreach (var tag in e.Tags.Keys.Where(k => !SafeTags.Contains(k)).ToList())
        {
            e.UnsetTag(tag);
        }

        return e;
    }

    /// <summary>Tags that say where the error happened, not who had it.</summary>
    private static readonly HashSet<string> SafeTags = new(StringComparer.OrdinalIgnoreCase) { "correlation_id", "logger", "level", "environment", "release", "SourceContext" };

    public static SentryTransaction ScrubTransaction(SentryTransaction t, SentryHint _)
    {
        t.User = new SentryUser();
        ScrubRequest(t.Request);
        return t;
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
