using Hally.Domain.Common;
using Microsoft.AspNetCore.Diagnostics;
using Microsoft.AspNetCore.Mvc;

namespace Hally.Api.Common;

/// <summary>Maps exceptions to RFC 9457 problem details.</summary>
public class ProblemExceptionHandler(IProblemDetailsService problems, ILogger<ProblemExceptionHandler> logger) : IExceptionHandler
{
    public async ValueTask<bool> TryHandleAsync(HttpContext ctx, Exception ex, CancellationToken ct)
    {
        var (status, code, title) = ex switch
        {
            Features.ChildMode.PairingBusyException p => (StatusCodes.Status429TooManyRequests, p.Code, p.Message),
            DomainException d => (StatusCodes.Status422UnprocessableEntity, d.Code, d.Message),
            NotFoundException n => (StatusCodes.Status404NotFound, n.Code, n.Message),
            ForbiddenException f => (StatusCodes.Status403Forbidden, f.Code, f.Message),
            Features.Consents.HealthConsentException h => (StatusCodes.Status409Conflict, h.Code, h.Message),
            Features.Proposals.ConflictException c => (StatusCodes.Status409Conflict, c.Code, c.Message),
            Features.Billing.PlanLimitException l => (StatusCodes.Status402PaymentRequired, l.Code, l.Message),
            Features.Billing.AssistantFairUseException a => (StatusCodes.Status429TooManyRequests, Features.Billing.AssistantFairUseException.Code, a.Message),
            Features.Billing.BillingUnavailableException b => (StatusCodes.Status503ServiceUnavailable, "billing.store_unavailable", b.Message),
            Infrastructure.Ai.AiUnavailableException => (StatusCodes.Status503ServiceUnavailable, "ai.unavailable", "The AI assistant is temporarily unavailable."),
            Features.Calls.CallsUnavailableException => (StatusCodes.Status503ServiceUnavailable, "call.unavailable", "Calls are not set up on this server."),
            AuthRequiredException => (StatusCodes.Status401Unauthorized, "auth.unauthorized", "Unauthorized."),
            _ => (StatusCodes.Status500InternalServerError, "server.error", "An unexpected error occurred."),
        };

        if (status == 500)
        {
            logger.LogError(ex, "Unhandled exception");
        }

        ctx.Response.StatusCode = status;
        var details = new ProblemDetails { Status = status, Title = title, Type = $"https://hally.app/problems/{code}" };
        details.Extensions["code"] = code;
        if (ex is Features.ChildMode.ExitPinWrongException wrong)
        {
            details.Extensions["triesLeft"] = wrong.TriesLeft;
        }

        if (ex is Features.Consents.HealthConsentException consent)
        {
            // The app opens the health consent sheet for this person (or explains they said no), then retries.
            details.Extensions["childId"] = consent.ChildId;
        }

        if (ex is Features.Billing.PlanLimitException limit)
        {
            // The app opens the paywall with this trigger; the limit is shown in the copy.
            details.Extensions["trigger"] = limit.Trigger;
            details.Extensions["limit"] = limit.Limit;
        }

        if (ex is Features.Billing.AssistantFairUseException fairUse)
        {
            // Not a paywall: the app says the monthly allowance renews on resetsAt.
            details.Extensions["limit"] = fairUse.Limit;
            details.Extensions["resetsAt"] = fairUse.ResetsAt;
        }

        return await problems.TryWriteAsync(new() { HttpContext = ctx, ProblemDetails = details, Exception = ex });
    }
}

public class NotFoundException(string code, string message) : Exception(message)
{
    public string Code { get; } = code;
}

/// <summary>The caller is in the family but may not do this particular thing (403).</summary>
public class ForbiddenException(string code, string message) : Exception(message)
{
    public string Code { get; } = code;
}
