using Hangfire.States;
using Hangfire.Storage;

namespace Hally.Api.Features.Notifications;

/// <summary>Logs a background job as an error once Hangfire gives up on it (all retries used). Retries in between stay
/// warnings from Hangfire itself, so a job that fails once and then works does not page anyone.</summary>
public sealed class JobFailureLogger(ILogger<JobFailureLogger> logger) : IApplyStateFilter
{
    public void OnStateApplied(ApplyStateContext context, IWriteOnlyTransaction transaction)
    {
        if (context.NewState is FailedState failed)
        {
            var job = context.BackgroundJob.Job;
            logger.LogError(failed.Exception, "Background job {JobType}.{JobMethod} failed after all retries",
                job?.Type.Name ?? "unknown", job?.Method.Name ?? "unknown");
        }
    }

    public void OnStateUnapplied(ApplyStateContext context, IWriteOnlyTransaction transaction)
    {
    }
}
