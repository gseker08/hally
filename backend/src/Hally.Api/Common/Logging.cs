using System.Diagnostics;
using System.Text.RegularExpressions;
using Serilog;
using Serilog.Context;
using Serilog.Core;
using Serilog.Events;
using Serilog.Formatting.Compact;

namespace Hally.Api.Common;

/// <summary>Structured logging (docs/logging.md): Serilog to the console (JSON with <c>Logs:Json</c>), to Seq when
/// <c>Seq:ServerUrl</c> is set, and errors to Sentry when <c>Sentry:Dsn</c> is set. Every string property passes
/// through <see cref="LogScrubber"/> first, so link tokens, e-mail addresses and phone numbers never reach a sink.</summary>
public static partial class Logging
{
    /// <summary>Warnings from these sources also go to Sentry: they mean an outside service (push, AI, calls, the
    /// stores) is failing, which users notice before the logs do. Sentry groups them and its alert rules e-mail.</summary>
    public static readonly string[] AlertSources =
    [
        "Hally.Api.Features.Notifications",
        "Hally.Infrastructure.Ai",
        "Hally.Api.Features.Calls",
        "Hally.Api.Features.Billing",
    ];

    public static void AddHallyLogging(this WebApplicationBuilder builder)
    {
        var config = builder.Configuration;
        var sentry = !string.IsNullOrWhiteSpace(config["Sentry:Dsn"]);
        builder.Host.UseSerilog((ctx, cfg) =>
        {
            cfg.ReadFrom.Configuration(ctx.Configuration)
                .Enrich.FromLogContext()
                .Enrich.WithProperty("Application", "hally-api")
                .Enrich.With<ScrubbingEnricher>();

            if (ctx.Configuration.GetValue<bool>("Logs:Json"))
            {
                cfg.WriteTo.Console(new RenderedCompactJsonFormatter());
            }
            else
            {
                cfg.WriteTo.Console(outputTemplate: "[{Timestamp:HH:mm:ss} {Level:u3}] {Message:lj} {CorrelationId}{NewLine}{Exception}");
            }

            var seqUrl = ctx.Configuration["Seq:ServerUrl"];
            if (!string.IsNullOrWhiteSpace(seqUrl))
            {
                cfg.WriteTo.Seq(seqUrl, apiKey: NullIfEmpty(ctx.Configuration["Seq:ApiKey"]));
            }

            if (sentry)
            {
                // The SDK is set up by ErrorMonitoring (UseSentry); since Sentry.Serilog 5 the sink never initialises it.
                cfg.WriteTo.Sentry(o =>
                {
                    o.MinimumEventLevel = LogEventLevel.Error;
                    o.MinimumBreadcrumbLevel = LogEventLevel.Fatal; // breadcrumbs are dropped anyway (ErrorMonitoring)
                });
                cfg.WriteTo.Logger(lc => lc
                    .Filter.ByIncludingOnly(e => e.Level == LogEventLevel.Warning && IsAlertSource(e))
                    .WriteTo.Sentry(o =>
                    {
                        o.MinimumEventLevel = LogEventLevel.Warning;
                        o.MinimumBreadcrumbLevel = LogEventLevel.Fatal;
                    }));
            }
        });
    }

    /// <summary>One line per request: method, path with tokens masked, status, time, and who asked (ids only).</summary>
    public static IApplicationBuilder UseHallyRequestLogging(this IApplicationBuilder app) => app.UseSerilogRequestLogging(o =>
    {
        o.IncludeQueryInRequestPath = false;
        o.GetMessageTemplateProperties = (ctx, path, elapsed, status) =>
        [
            new LogEventProperty("RequestMethod", new ScalarValue(ctx.Request.Method)),
            new LogEventProperty("RequestPath", new ScalarValue(LogScrubber.Mask(path))),
            new LogEventProperty("StatusCode", new ScalarValue(status)),
            new LogEventProperty("Elapsed", new ScalarValue(elapsed)),
        ];
        o.EnrichDiagnosticContext = (diag, ctx) =>
        {
            if (ctx.User.FindFirst("sub")?.Value is { } userId)
            {
                diag.Set("UserId", userId);
            }

            if (ctx.User.FindFirst(Auth.ChildDeviceAuth.ChildIdClaim)?.Value is { } childId)
            {
                diag.Set("ChildId", childId);
            }

            if (ctx.Request.RouteValues.TryGetValue("familyId", out var familyId) && familyId is not null)
            {
                diag.Set("FamilyId", familyId.ToString());
            }

            if (ctx.GetEndpoint()?.DisplayName is { } endpoint)
            {
                diag.Set("Endpoint", LogScrubber.Mask(endpoint));
            }
        };
        // A 500 is already logged as an error (with its exception) by ProblemExceptionHandler, which Sentry reports;
        // the summary line stays a warning so it is not a second Sentry event. Health checks would drown the rest.
        o.GetLevel = (ctx, _, ex) => ex is not null || ctx.Response.StatusCode >= 500
            ? LogEventLevel.Warning
            : ctx.Request.Path.StartsWithSegments("/health") ? LogEventLevel.Verbose : LogEventLevel.Information;
    });

    /// <summary>Gives every request a correlation id: the caller's <c>X-Correlation-Id</c> when it is a plain short
    /// id, otherwise the trace id. It is sent back in the response, added to every log line of the request and
    /// tagged on Sentry events, so one id finds a user's failing request everywhere.</summary>
    public static IApplicationBuilder UseCorrelationId(this IApplicationBuilder app) => app.Use(async (ctx, next) =>
    {
        var id = CorrelationIdFrom(ctx.Request.Headers[CorrelationHeader].ToString())
                 ?? Activity.Current?.TraceId.ToString()
                 ?? ctx.TraceIdentifier;
        ctx.Response.Headers[CorrelationHeader] = id;
        Sentry.SentrySdk.ConfigureScope(s => s.SetTag("correlation_id", id));
        using (LogContext.PushProperty("CorrelationId", id))
        {
            await next();
        }
    });

    public const string CorrelationHeader = "X-Correlation-Id";

    /// <summary>Accepts only 8–64 letters, digits, '-', '_' or '.', so a header cannot inject text into the logs.</summary>
    public static string? CorrelationIdFrom(string? header) =>
        !string.IsNullOrEmpty(header) && CorrelationPattern().IsMatch(header) ? header : null;

    private static bool IsAlertSource(LogEvent e) =>
        e.Properties.TryGetValue(Constants.SourceContextPropertyName, out var v)
        && v is ScalarValue { Value: string source }
        && AlertSources.Any(s => source.StartsWith(s, StringComparison.Ordinal));

    private static string? NullIfEmpty(string? s) => string.IsNullOrWhiteSpace(s) ? null : s;

    [GeneratedRegex("^[A-Za-z0-9._-]{8,64}$")]
    private static partial Regex CorrelationPattern();
}

/// <summary>Masks secrets and personal data in every string property of a log event before any sink sees it.</summary>
public sealed class ScrubbingEnricher : ILogEventEnricher
{
    public void Enrich(LogEvent logEvent, ILogEventPropertyFactory propertyFactory)
    {
        foreach (var (name, value) in logEvent.Properties.ToList())
        {
            if (value is ScalarValue { Value: string s } && LogScrubber.Mask(s) is var masked && masked != s)
            {
                logEvent.AddOrUpdateProperty(new LogEventProperty(name, new ScalarValue(masked)));
            }
        }
    }
}

/// <summary>What never goes into a log or an error report.</summary>
public static partial class LogScrubber
{
    /// <summary>Link tokens in paths (helper links /s/, invitations /i/ and /invitations/, calendar feeds /ics/),
    /// e-mail addresses and phone numbers.</summary>
    public static string Mask(string? text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return text ?? string.Empty;
        }

        var masked = TokenSegment().Replace(text, "$1/[token]");
        masked = Email().Replace(masked, "[email]");
        masked = Phone().Replace(masked, "[phone]");
        return masked;
    }

    /// <summary>Only the path-token rule, for URLs (Sentry requests and breadcrumbs).</summary>
    public static string MaskTokens(string url) => TokenSegment().Replace(url, "$1/[token]");

    /// <summary>User, family, child and record ids (GUIDs): fine in our own logs, not in error reports sent abroad.</summary>
    public static string MaskIds(string? text) => string.IsNullOrEmpty(text) ? text ?? string.Empty : Guid().Replace(text, "[id]");

    [GeneratedRegex(@"\b[0-9a-fA-F]{8}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{12}\b")]
    private static partial Regex Guid();

    [GeneratedRegex(@"(/(?:s|i|invitations|ics))/[^/?#\s""]+", RegexOptions.IgnoreCase)]
    private static partial Regex TokenSegment();

    [GeneratedRegex(@"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")]
    private static partial Regex Email();

    // +90 5xx xxx xx xx and similar: a plus or a leading 0, then 9+ digits with optional spaces or dashes.
    [GeneratedRegex(@"(?<![\w-])(?:\+\d{1,3}[\s-]?|0)\(?\d{3}\)?[\s-]?\d{3}[\s-]?\d{2}[\s-]?\d{2}(?![\w-])")]
    private static partial Regex Phone();
}
