using Hangfire;
using Hangfire.PostgreSql;

namespace Hally.Api.Features.Notifications;

public static class JobScheduling
{
    /// <summary>Hangfire with PostgreSQL storage. Disabled with <c>Jobs:Enabled=false</c> (tests call the jobs directly).</summary>
    public static IServiceCollection AddHallyJobs(this IServiceCollection services, IConfiguration config, string connectionString)
    {
        services.AddScoped<NotificationPublisher>();
        services.AddScoped<Messages.MessagePush>();
        services.AddScoped<ReminderDispatcher>();
        services.AddScoped<EveningPrepJob>();
        services.AddScoped<RetentionJob>();
        services.AddScoped<Privacy.CaregiverExpiryJob>();
        services.AddScoped<Billing.SubscriptionRefreshJob>();
        services.AddScoped<Billing.TrialEndingJob>();
        services.AddScoped<ScreenTime.ScreenTimeService>();
        services.AddScoped<Bedtime.BedtimeService>();
        services.AddScoped<Asks.AskService>();
        services.AddScoped<Allowance.AllowanceService>();
        services.AddScoped<Exams.ExamService>();
        services.AddScoped<Approvals.ApprovalService>();
        services.AddScoped<Calls.CallService>();
        services.AddSingleton<Calls.LiveKitTokens>();
        services.AddScoped<SpecialDays.SpecialDayService>();
        services.AddScoped<Expecting.PregnancyService>();
        services.AddScoped<Expecting.PregnancyKickService>();
        services.AddScoped<Expecting.PregnancyNameService>();
        services.AddScoped<Expecting.PregnancyNameIdeaService>();
        services.AddScoped<Expecting.PregnancyCheckupService>();
        services.AddScoped<Expecting.PregnancyPrepService>();
        services.AddScoped<Expecting.PregnancyHelpService>();
        services.AddScoped<Rides.RideService>();
        services.AddScoped<Expenses.CostAccess>();
        services.AddScoped<Expenses.RecurringExpenseJob>();
        services.AddScoped<Shopping.ElderNeedService>();
        services.AddScoped<Prep.PrepService>();
        services.AddScoped<Album.AlbumService>();
        services.AddScoped<Vault.VaultService>();
        services.AddScoped<School.SchoolReader>();
        services.AddScoped<School.SchoolService>();
        services.AddScoped<Briefing.BriefingService>();
        services.AddScoped<Tips.TipsService>();
        services.AddScoped<Summary.WeeklyReportService>();
        services.AddScoped<ChildMode.ChildModeService>();
        services.AddScoped<ChildMode.ChildDevicePush>();
        services.AddScoped<ChildMode.ExtraTime>();
        services.AddScoped<ChildMode.ScreenCodes>();
        services.AddScoped<ChildMode.ChildAppService>();
        services.AddScoped<ScreenTime.ScreenTimeGoalJob>();
        services.AddScoped<ChildMode.ChildSilenceJob>();
        services.AddScoped<Medications.MedicationService>();
        services.AddScoped<Health.EmergencyCardService>();
        services.AddScoped<Medications.MedicationDueJob>();
        services.AddScoped<Study.StudyCheckInJob>();
        services.AddScoped<Medications.MedicationScheduleJob>();
        services.AddScoped<Elder.ElderCareService>();
        services.AddScoped<Elder.ElderCheckInJob>();
        services.AddScoped<Elder.CareVisitService>();
        services.AddScoped<Elder.CareVisitJob>();
        services.AddScoped<Health.VaccineDueJob>();
        services.AddScoped<NightRota.NightRotaJob>();
        services.AddScoped<Goals.FamilyGoalService>();
        services.AddScoped<Location.LocationService>();
        if (!config.GetValue("Jobs:Enabled", true))
        {
            return services;
        }

        services.AddHangfire(h => h
            .SetDataCompatibilityLevel(CompatibilityLevel.Version_180)
            .UseSimpleAssemblyNameTypeSerializer()
            .UseRecommendedSerializerSettings()
            .UsePostgreSqlStorage(o => o.UseNpgsqlConnection(connectionString), new PostgreSqlStorageOptions { SchemaName = "hangfire" }));
        services.AddHangfireServer(o => o.WorkerCount = Math.Max(2, Environment.ProcessorCount));
        return services;
    }

    public static void UseHallyJobs(this WebApplication app)
    {
        if (!app.Configuration.GetValue("Jobs:Enabled", true))
        {
            return;
        }

        GlobalJobFilters.Filters.Add(new JobFailureLogger(app.Services.GetRequiredService<ILogger<JobFailureLogger>>()));
        var jobs = app.Services.GetRequiredService<IRecurringJobManager>();
        jobs.AddOrUpdate<ReminderDispatcher>("reminders", j => j.RunAsync(CancellationToken.None), Cron.Minutely());
        jobs.AddOrUpdate<EveningPrepJob>("evening-prep", j => j.RunAsync(CancellationToken.None), "*/15 * * * *");
        jobs.AddOrUpdate<RetentionJob>("retention", j => j.RunAsync(CancellationToken.None), "30 3 * * *");
        jobs.AddOrUpdate<ScreenTime.ScreenTimeGoalJob>("screen-time-goals", j => j.RunAsync(CancellationToken.None), Cron.Minutely());
        jobs.AddOrUpdate<ChildMode.ChildSilenceJob>("child-silence", j => j.RunAsync(CancellationToken.None), "*/30 * * * *");
        jobs.AddOrUpdate<Medications.MedicationDueJob>("medication-due", j => j.RunAsync(CancellationToken.None), Cron.Minutely());
        jobs.AddOrUpdate<Study.StudyCheckInJob>("study-checkins", j => j.RunAsync(CancellationToken.None), Cron.Minutely());
        jobs.AddOrUpdate<Medications.MedicationScheduleJob>("medication-schedule", j => j.RunAsync(CancellationToken.None), Cron.Minutely());
        jobs.AddOrUpdate<Elder.ElderCheckInJob>("elder-checkin", j => j.RunAsync(CancellationToken.None), Cron.Minutely());
        jobs.AddOrUpdate<Elder.CareVisitJob>("care-visits", j => j.RunAsync(CancellationToken.None), Cron.Minutely());
        jobs.AddOrUpdate<Health.VaccineDueJob>("vaccine-due", j => j.RunAsync(CancellationToken.None), Cron.Hourly());
        jobs.AddOrUpdate<NightRota.NightRotaJob>("night-rota", j => j.RunAsync(CancellationToken.None), Cron.Minutely());
        jobs.AddOrUpdate<Goals.FamilyGoalService>("family-goals", j => j.CheckAllAsync(CancellationToken.None), "*/10 * * * *");
        jobs.AddOrUpdate<Allowance.AllowanceService>("weekly-allowance", j => j.WeeklyAsync(CancellationToken.None), "5 * * * *");
        jobs.AddOrUpdate<Calls.CallService>("call-sweep", j => j.SweepAsync(CancellationToken.None), Cron.Minutely());
        jobs.AddOrUpdate<Exams.ExamService>("exam-evenings", j => j.EveningAsync(CancellationToken.None), "*/15 * * * *");
        jobs.AddOrUpdate<Rides.RideService>("ride-alerts", j => j.AlertAsync(CancellationToken.None), "*/15 * * * *");
        jobs.AddOrUpdate<Shopping.ElderNeedService>("elder-needs", j => j.RemindAsync(CancellationToken.None), "*/15 * * * *");
        jobs.AddOrUpdate<Expenses.RecurringExpenseJob>("recurring-expenses", j => j.RunAsync(CancellationToken.None), "25 * * * *");
        jobs.AddOrUpdate<Vault.VaultService>("vault-expiry", j => j.ExpiryAsync(CancellationToken.None), "5 * * * *");
        jobs.AddOrUpdate<Prep.PrepService>("prep-evenings", j => j.EveningAsync(CancellationToken.None), "*/15 * * * *");
        jobs.AddOrUpdate<SpecialDays.SpecialDayService>("special-days", j => j.RemindAsync(CancellationToken.None), "*/15 * * * *");
        jobs.AddOrUpdate<School.SchoolService>("school-evenings", j => j.EveningAsync(CancellationToken.None), "*/15 * * * *");
        jobs.AddOrUpdate<Briefing.BriefingService>("morning-briefing", j => j.MorningAsync(CancellationToken.None), "*/5 * * * *");
        jobs.AddOrUpdate<Summary.WeeklyReportService>("weekly-report", j => j.WeeklyAsync(CancellationToken.None), "*/15 * * * *");
        jobs.AddOrUpdate<Tips.TipsService>("tips-screen-restore", j => j.RestoreScreenGoalsAsync(CancellationToken.None), "10 * * * *");
        jobs.AddOrUpdate<Privacy.CaregiverExpiryJob>("caregiver-expiry", j => j.RunAsync(CancellationToken.None), Cron.Hourly());
        jobs.AddOrUpdate<Location.LocationService>("location-expiry", j => j.ExpireAsync(CancellationToken.None), "*/5 * * * *");
        jobs.AddOrUpdate<Billing.SubscriptionRefreshJob>("subscription-refresh", j => j.RunAsync(CancellationToken.None), Cron.Hourly());
        jobs.AddOrUpdate<Billing.TrialEndingJob>("trial-ending", j => j.RunAsync(CancellationToken.None), "20 * * * *");
    }
}
