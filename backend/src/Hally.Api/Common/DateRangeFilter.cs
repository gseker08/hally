using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Filters;

namespace Hally.Api.Common;

/// <summary>Dates in the route or query string (a day, a week start, a from/to range) must lie in 2000-2100. A missing
/// or absurd one (0001-01-01, 9999-12-31) is a 400 <c>request.date_invalid</c> instead of an overflow deep in the date
/// math (500). Request bodies are checked by their own validators.</summary>
public sealed class DateRangeFilter : IActionFilter
{
    private static readonly DateOnly Min = new(2000, 1, 1);
    private static readonly DateOnly Max = new(2100, 12, 31);

    public void OnActionExecuting(ActionExecutingContext context)
    {
        foreach (var (name, value) in context.ActionArguments)
        {
            var day = value switch
            {
                DateOnly d => d,
                DateTimeOffset o => DateOnly.FromDateTime(o.UtcDateTime),
                DateTime t => DateOnly.FromDateTime(t),
                _ => (DateOnly?)null,
            };

            if (day is { } d2 && (d2 < Min || d2 > Max))
            {
                var problem = new ProblemDetails
                {
                    Status = StatusCodes.Status400BadRequest,
                    Title = $"'{name}' must be a date between 2000 and 2100.",
                    Type = "https://hally.app/problems/request.date_invalid",
                };
                problem.Extensions["code"] = "request.date_invalid";
                context.Result = new ObjectResult(problem) { StatusCode = StatusCodes.Status400BadRequest };
                return;
            }
        }
    }

    public void OnActionExecuted(ActionExecutedContext context)
    {
    }
}
