using Hally.Domain.Assistant;
using Hally.Domain.Billing;
using Hally.Domain.Capture;
using Hally.Domain.Common;
using Hally.Domain.Duties;
using Hally.Domain.Expenses;
using Hally.Domain.Families;
using Hally.Domain.Feeding;
using Hally.Domain.Habits;
using Hally.Domain.Health;
using Hally.Domain.Messaging;
using Hally.Domain.Notifications;
using Hally.Domain.Planning;
using Hally.Domain.Points;
using Hally.Domain.ScreenTime;
using Hally.Domain.Sharing;
using Hally.Domain.Shopping;
using Hally.Domain.Sleep;
using Hally.Domain.Study;
using Hally.Domain.Users;
using Hally.Infrastructure.Analytics;
using Microsoft.EntityFrameworkCore;

namespace Hally.Infrastructure.Persistence;

public class HallyDbContext(DbContextOptions<HallyDbContext> options) : DbContext(options)
{
    public DbSet<User> Users => Set<User>();
    public DbSet<ExternalLogin> ExternalLogins => Set<ExternalLogin>();
    public DbSet<RefreshToken> RefreshTokens => Set<RefreshToken>();
    public DbSet<Family> Families => Set<Family>();
    public DbSet<FamilyMember> FamilyMembers => Set<FamilyMember>();
    public DbSet<Child> Children => Set<Child>();
    public DbSet<Invitation> Invitations => Set<Invitation>();
    public DbSet<IdempotencyRecord> IdempotencyRecords => Set<IdempotencyRecord>();
    public DbSet<AnalyticsEvent> AnalyticsEvents => Set<AnalyticsEvent>();
    public DbSet<FamilyTask> Tasks => Set<FamilyTask>();
    public DbSet<CalendarEvent> Events => Set<CalendarEvent>();
    public DbSet<Capture> Captures => Set<Capture>();
    public DbSet<Proposal> Proposals => Set<Proposal>();
    public DbSet<AuditEntry> AuditEntries => Set<AuditEntry>();
    public DbSet<Reminder> Reminders => Set<Reminder>();
    public DbSet<Device> Devices => Set<Device>();
    public DbSet<Notification> Notifications => Set<Notification>();
    public DbSet<ShareLink> ShareLinks => Set<ShareLink>();
    public DbSet<ExternalEvent> ExternalEvents => Set<ExternalEvent>();
    public DbSet<CalendarFeed> CalendarFeeds => Set<CalendarFeed>();
    public DbSet<Conversation> Conversations => Set<Conversation>();
    public DbSet<ChatMessage> ChatMessages => Set<ChatMessage>();
    public DbSet<Subscription> Subscriptions => Set<Subscription>();
    public DbSet<Referral> Referrals => Set<Referral>();
    public DbSet<UsedOffer> UsedOffers => Set<UsedOffer>();
    public DbSet<Hally.Domain.Privacy.ConsentRecord> ConsentRecords => Set<Hally.Domain.Privacy.ConsentRecord>();
    public DbSet<MessageThread> MessageThreads => Set<MessageThread>();
    public DbSet<ChildReadState> ChildReadStates => Set<ChildReadState>();
    public DbSet<FamilyMessage> FamilyMessages => Set<FamilyMessage>();
    public DbSet<MessageReadState> MessageReadStates => Set<MessageReadState>();
    public DbSet<AlbumPhoto> AlbumPhotos => Set<AlbumPhoto>();
    public DbSet<ScreenTimeSession> ScreenTimeSessions => Set<ScreenTimeSession>();
    public DbSet<Medication> Medications => Set<Medication>();
    public DbSet<MedicationDose> MedicationDoses => Set<MedicationDose>();
    public DbSet<ShoppingItem> ShoppingItems => Set<ShoppingItem>();
    public DbSet<SleepEntry> SleepEntries => Set<SleepEntry>();
    public DbSet<FeedingEntry> FeedingEntries => Set<FeedingEntry>();
    public DbSet<DiaperEntry> DiaperEntries => Set<DiaperEntry>();
    public DbSet<NightRota> NightRotas => Set<NightRota>();
    public DbSet<NightRotaSwap> NightRotaSwaps => Set<NightRotaSwap>();
    public DbSet<Hally.Domain.Mood.MoodCheck> MoodChecks => Set<Hally.Domain.Mood.MoodCheck>();
    public DbSet<Hally.Domain.Activities.FamilyActivity> FamilyActivities => Set<Hally.Domain.Activities.FamilyActivity>();
    public DbSet<Hally.Domain.Goals.FamilyGoal> FamilyGoals => Set<Hally.Domain.Goals.FamilyGoal>();
    public DbSet<Hally.Domain.Bedtime.BedtimeRoutine> BedtimeRoutines => Set<Hally.Domain.Bedtime.BedtimeRoutine>();
    public DbSet<Hally.Domain.Bedtime.BedtimeRun> BedtimeRuns => Set<Hally.Domain.Bedtime.BedtimeRun>();
    public DbSet<Hally.Domain.Asks.AskPreset> AskPresets => Set<Hally.Domain.Asks.AskPreset>();
    public DbSet<Hally.Domain.Asks.ChildAsk> ChildAsks => Set<Hally.Domain.Asks.ChildAsk>();
    public DbSet<Hally.Domain.Location.LocationShare> LocationShares => Set<Hally.Domain.Location.LocationShare>();
    public DbSet<Hally.Domain.Location.Place> Places => Set<Hally.Domain.Location.Place>();
    public DbSet<Hally.Domain.Location.PlaceVisit> PlaceVisits => Set<Hally.Domain.Location.PlaceVisit>();
    public DbSet<Hally.Domain.Allowance.AllowancePlan> AllowancePlans => Set<Hally.Domain.Allowance.AllowancePlan>();
    public DbSet<Hally.Domain.Allowance.AllowanceRequest> AllowanceRequests => Set<Hally.Domain.Allowance.AllowanceRequest>();
    public DbSet<Hally.Domain.Care.HandoffReport> HandoffReports => Set<Hally.Domain.Care.HandoffReport>();
    public DbSet<Hally.Domain.Care.CaregiverHandover> CaregiverHandovers => Set<Hally.Domain.Care.CaregiverHandover>();
    public DbSet<Hally.Domain.Care.FormerCaregiver> FormerCaregivers => Set<Hally.Domain.Care.FormerCaregiver>();
    public DbSet<Hally.Domain.Care.CaregiverNote> CaregiverNotes => Set<Hally.Domain.Care.CaregiverNote>();
    public DbSet<StudySession> StudySessions => Set<StudySession>();
    public DbSet<Hally.Domain.School.Exam> Exams => Set<Hally.Domain.School.Exam>();
    public DbSet<SpecialDay> SpecialDays => Set<SpecialDay>();
    public DbSet<Hally.Domain.Expecting.Pregnancy> Pregnancies => Set<Hally.Domain.Expecting.Pregnancy>();
    public DbSet<Hally.Domain.Expecting.PregnancyKick> PregnancyKicks => Set<Hally.Domain.Expecting.PregnancyKick>();
    public DbSet<Hally.Domain.Expecting.PregnancyMemory> PregnancyMemories => Set<Hally.Domain.Expecting.PregnancyMemory>();
    public DbSet<Hally.Domain.Expecting.PregnancyCheckup> PregnancyCheckups => Set<Hally.Domain.Expecting.PregnancyCheckup>();
    public DbSet<Hally.Domain.Expecting.PregnancyCheckupQuestion> PregnancyCheckupQuestions => Set<Hally.Domain.Expecting.PregnancyCheckupQuestion>();
    public DbSet<Hally.Domain.Expecting.PregnancyPrepItem> PregnancyPrepItems => Set<Hally.Domain.Expecting.PregnancyPrepItem>();
    public DbSet<Hally.Domain.Expecting.PregnancyHelp> PregnancyHelps => Set<Hally.Domain.Expecting.PregnancyHelp>();
    public DbSet<Hally.Domain.Expecting.PregnancyFeeling> PregnancyFeelings => Set<Hally.Domain.Expecting.PregnancyFeeling>();
    public DbSet<Hally.Domain.Expecting.PregnancyNameVote> PregnancyNameVotes => Set<Hally.Domain.Expecting.PregnancyNameVote>();
    public DbSet<Hally.Domain.Expecting.PregnancyNameAdded> PregnancyNamesAdded => Set<Hally.Domain.Expecting.PregnancyNameAdded>();
    public DbSet<EventRide> EventRides => Set<EventRide>();
    public DbSet<PrepTemplate> PrepTemplates => Set<PrepTemplate>();
    public DbSet<PrepList> PrepLists => Set<PrepList>();
    public DbSet<PrepItem> PrepItems => Set<PrepItem>();
    public DbSet<Hally.Domain.Vault.VaultDocument> VaultDocuments => Set<Hally.Domain.Vault.VaultDocument>();
    public DbSet<Hally.Domain.Vault.VaultFile> VaultFiles => Set<Hally.Domain.Vault.VaultFile>();
    public DbSet<Hally.Domain.School.SchoolPlan> SchoolPlans => Set<Hally.Domain.School.SchoolPlan>();
    public DbSet<Hally.Domain.School.SchoolBreak> SchoolBreaks => Set<Hally.Domain.School.SchoolBreak>();
    public DbSet<Hally.Domain.School.Lesson> Lessons => Set<Hally.Domain.School.Lesson>();
    public DbSet<Hally.Domain.School.BagCheck> BagChecks => Set<Hally.Domain.School.BagCheck>();
    public DbSet<Hally.Domain.Tips.TipDismissal> TipDismissals => Set<Hally.Domain.Tips.TipDismissal>();
    public DbSet<Chore> Chores => Set<Chore>();
    public DbSet<Reward> Rewards => Set<Reward>();
    public DbSet<PointEntry> PointEntries => Set<PointEntry>();
    public DbSet<Hally.Domain.ChildMode.ChildDevice> ChildDevices => Set<Hally.Domain.ChildMode.ChildDevice>();
    public DbSet<Hally.Domain.Calls.Call> Calls => Set<Hally.Domain.Calls.Call>();
    public DbSet<Hally.Domain.ChildMode.PairingCode> PairingCodes => Set<Hally.Domain.ChildMode.PairingCode>();
    public DbSet<Hally.Domain.ChildMode.ChildClaim> ChildClaims => Set<Hally.Domain.ChildMode.ChildClaim>();
    public DbSet<Hally.Domain.ChildMode.ScreenUsage> ScreenUsages => Set<Hally.Domain.ChildMode.ScreenUsage>();
    public DbSet<Hally.Domain.ChildMode.ScreenBonus> ScreenBonuses => Set<Hally.Domain.ChildMode.ScreenBonus>();
    public DbSet<Hally.Domain.ChildMode.ScreenCode> ScreenCodes => Set<Hally.Domain.ChildMode.ScreenCode>();
    public DbSet<Hally.Domain.ChildMode.ChildApp> ChildApps => Set<Hally.Domain.ChildMode.ChildApp>();
    public DbSet<Hally.Domain.ChildMode.ChildSite> ChildSites => Set<Hally.Domain.ChildMode.ChildSite>();
    public DbSet<Habit> Habits => Set<Habit>();
    public DbSet<Hally.Domain.Approvals.PendingChange> PendingChanges => Set<Hally.Domain.Approvals.PendingChange>();
    public DbSet<HabitCheck> HabitChecks => Set<HabitCheck>();
    public DbSet<DutyRule> DutyRules => Set<DutyRule>();
    public DbSet<DutyOverride> DutyOverrides => Set<DutyOverride>();
    public DbSet<DutyDone> DutyDones => Set<DutyDone>();
    public DbSet<Expense> Expenses => Set<Expense>();
    public DbSet<Settlement> Settlements => Set<Settlement>();
    public DbSet<CareCostSettings> CareCostSettings => Set<CareCostSettings>();
    public DbSet<HealthProfile> HealthProfiles => Set<HealthProfile>();
    public DbSet<VaccineRecord> Vaccines => Set<VaccineRecord>();
    public DbSet<GrowthMeasurement> GrowthMeasurements => Set<GrowthMeasurement>();
    public DbSet<Measurement> Measurements => Set<Measurement>();
    public DbSet<ElderCheckIn> ElderCheckIns => Set<ElderCheckIn>();
    public DbSet<HelpCall> HelpCalls => Set<HelpCall>();
    public DbSet<MeasurementRange> MeasurementRanges => Set<MeasurementRange>();
    public DbSet<HealthAppointment> HealthAppointments => Set<HealthAppointment>();
    public DbSet<AppointmentQuestion> AppointmentQuestions => Set<AppointmentQuestion>();
    public DbSet<EmergencyContact> EmergencyContacts => Set<EmergencyContact>();
    public DbSet<CareVisitPlan> CareVisitPlans => Set<CareVisitPlan>();
    public DbSet<CareVisitLog> CareVisitLogs => Set<CareVisitLog>();

    protected override void OnModelCreating(ModelBuilder b)
    {
        b.Entity<User>(e =>
        {
            e.Property(x => x.Email).HasMaxLength(320).IsRequired();
            e.Property(x => x.DisplayName).HasMaxLength(80).IsRequired();
            e.Property(x => x.Locale).HasMaxLength(5).IsRequired();
            e.Property(x => x.EveningPrepEnabled).HasDefaultValue(true);
            e.Property(x => x.EveningPrepHour).HasDefaultValue(20);
            e.HasIndex(x => x.Email);
            e.HasMany(x => x.Logins).WithOne().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
            e.Navigation(x => x.Logins).UsePropertyAccessMode(PropertyAccessMode.Field);
        });

        b.Entity<ExternalLogin>(e =>
        {
            e.Property(x => x.Provider).HasMaxLength(20).IsRequired();
            e.Property(x => x.Subject).HasMaxLength(255).IsRequired();
            e.HasIndex(x => new { x.Provider, x.Subject }).IsUnique();
        });

        b.Entity<RefreshToken>(e =>
        {
            e.Property(x => x.TokenHash).HasMaxLength(64).IsRequired();
            e.HasIndex(x => x.TokenHash).IsUnique();
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Family>(e =>
        {
            e.Property(x => x.Name).HasMaxLength(80).IsRequired();
            e.Property(x => x.TimeZoneId).HasMaxLength(64).IsRequired();
            e.Property(x => x.WeatherPlace).HasMaxLength(80);
            e.Property(x => x.ChildExitPinHash).HasMaxLength(120);
            e.Property(x => x.PhotoKey).HasMaxLength(120);
            e.Property(x => x.PhotoContentType).HasMaxLength(40);
            e.Property(x => x.ReferralCode).HasMaxLength(12);
            e.HasIndex(x => x.ReferralCode).IsUnique().HasFilter("referral_code IS NOT NULL");
            e.Property(x => x.ChildCallQuietHours).HasDefaultValue(true);
            e.HasMany(x => x.Members).WithOne().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasMany(x => x.Children).WithOne().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.Navigation(x => x.Members).UsePropertyAccessMode(PropertyAccessMode.Field);
            e.Navigation(x => x.Children).UsePropertyAccessMode(PropertyAccessMode.Field);
        });

        b.Entity<FamilyMember>(e =>
        {
            e.Property(x => x.Role).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Kinship).HasConversion<string>().HasMaxLength(24);
            e.Property(x => x.ChildIds).HasDefaultValueSql("'{}'::uuid[]");
            e.Property(x => x.FocusAreas).HasDefaultValueSql("'{}'::text[]");
            e.HasIndex(x => new { x.FamilyId, x.UserId }).IsUnique();
            e.HasIndex(x => x.UserId);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
            e.Property(x => x.PhotoKey).HasMaxLength(120);
            e.Property(x => x.PhotoContentType).HasMaxLength(40);
            e.Property(x => x.Look).HasMaxLength(AvatarLook.MaxLength);
        });

        b.Entity<Child>(e =>
        {
            e.Property(x => x.FirstName).HasMaxLength(40).IsRequired();
            e.Property(x => x.Color).HasMaxLength(16).IsRequired().HasDefaultValue("sky");
            e.Property(x => x.WebFilterSafe).HasDefaultValue(true);
            e.Property(x => x.PhotoKey).HasMaxLength(120);
            e.Property(x => x.PhotoContentType).HasMaxLength(40);
            e.Property(x => x.Look).HasMaxLength(AvatarLook.MaxLength);
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(12).HasDefaultValue(CareKind.Child);
            e.Property(x => x.Relation).HasConversion<string>().HasMaxLength(24);
            e.Property(x => x.ConsentMode).HasConversion<string>().HasMaxLength(20);
        });

        b.Entity<Invitation>(e =>
        {
            e.Property(x => x.TokenHash).HasMaxLength(64).IsRequired();
            e.Property(x => x.Role).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Kinship).HasConversion<string>().HasMaxLength(24);
            e.Property(x => x.ChildIds).HasDefaultValueSql("'{}'::uuid[]");
            e.HasIndex(x => x.TokenHash).IsUnique();
            e.HasOne(x => x.Family).WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<IdempotencyRecord>(e =>
        {
            e.HasKey(x => new { x.Scope, x.Key });
            e.Property(x => x.Scope).HasMaxLength(64);
            e.Property(x => x.Key).HasMaxLength(100);
            e.Property(x => x.RequestHash).HasMaxLength(64).IsRequired();
            e.Property(x => x.ResponseBody).HasColumnType("jsonb");
        });

        b.Entity<AnalyticsEvent>(e =>
        {
            e.Property(x => x.Name).HasMaxLength(64).IsRequired();
            e.Property(x => x.Properties).HasColumnType("jsonb");
            e.HasIndex(x => new { x.Name, x.OccurredAt });
            e.HasIndex(x => new { x.FamilyId, x.OccurredAt });
        });

        b.Entity<FamilyTask>(e =>
        {
            e.ToTable("tasks");
            e.Property(x => x.Title).HasMaxLength(200).IsRequired();
            e.Property(x => x.Notes).HasMaxLength(2000);
            e.Property(x => x.State).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.ChildIds).HasDefaultValueSql("'{}'::uuid[]");
            e.HasIndex(x => new { x.FamilyId, x.State, x.DueAt });
            // "Done today" on Today and the Done list (newest first) read finished tasks by completion time.
            e.HasIndex(x => new { x.FamilyId, x.State, x.CompletedAt });
            e.HasIndex(x => x.SourceProposalId).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<CalendarEvent>(e =>
        {
            e.ToTable("events");
            e.Property(x => x.Title).HasMaxLength(200).IsRequired();
            e.Property(x => x.Location).HasMaxLength(200);
            e.Ignore(x => x.EffectiveEnd);
            e.Ignore(x => x.SeriesStartsAt);
            e.Ignore(x => x.NeedsRides);
            e.Property(x => x.Repeat).HasConversion<string>().HasMaxLength(16);
            e.Property(x => x.ChildIds).HasDefaultValueSql("'{}'::uuid[]");
            e.HasIndex(x => new { x.FamilyId, x.StartsAt });
            e.HasIndex(x => x.SourceProposalId).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Capture>(e =>
        {
            e.Property(x => x.Source).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Status).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Text).HasMaxLength(20000);
            e.Property(x => x.StorageKey).HasMaxLength(200);
            e.Property(x => x.ContentType).HasMaxLength(100);
            e.Property(x => x.ExtraFiles).HasMaxLength(2000);
            e.Ignore(x => x.Files);
            e.Property(x => x.FailureCode).HasMaxLength(64);
            e.Property(x => x.Summary).HasMaxLength(500);
            e.HasIndex(x => new { x.FamilyId, x.CreatedAt });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Proposal>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Status).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Payload).HasColumnType("jsonb").IsRequired();
            e.Property(x => x.Fingerprint).HasMaxLength(64).IsRequired();
            e.Property(x => x.Version).IsRowVersion();
            e.HasIndex(x => new { x.FamilyId, x.Status });
            e.HasIndex(x => new { x.FamilyId, x.Fingerprint });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Capture>().WithMany().HasForeignKey(x => x.CaptureId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<AuditEntry>(e =>
        {
            e.ToTable("audit_log");
            e.Property(x => x.Action).HasMaxLength(64).IsRequired();
            e.Property(x => x.EntityType).HasMaxLength(64).IsRequired();
            e.Property(x => x.Data).HasColumnType("jsonb");
            e.HasIndex(x => new { x.FamilyId, x.At });
        });

        b.Entity<Reminder>(e =>
        {
            e.Property(x => x.Target).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Status).HasConversion<string>().HasMaxLength(20);
            e.HasIndex(x => new { x.Status, x.FireAt });
            e.HasIndex(x => new { x.FamilyId, x.TargetId });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Device>(e =>
        {
            e.Property(x => x.Platform).HasMaxLength(10).IsRequired();
            e.Property(x => x.Token).HasMaxLength(512).IsRequired();
            e.Property(x => x.VoipToken).HasMaxLength(200);
            e.HasIndex(x => x.Token).IsUnique();
            e.HasIndex(x => x.UserId);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Notification>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.TargetKind).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Title).HasMaxLength(200).IsRequired();
            e.Property(x => x.Body).HasMaxLength(1000).IsRequired();
            e.Property(x => x.DedupKey).HasMaxLength(120).IsRequired();
            e.HasIndex(x => x.DedupKey).IsUnique();
            e.HasIndex(x => new { x.UserId, x.CreatedAt });
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<ExternalEvent>(e =>
        {
            e.Property(x => x.SourceKey).HasMaxLength(ExternalEvent.MaxSourceKey).IsRequired();
            e.Property(x => x.CalendarName).HasMaxLength(ExternalEvent.MaxCalendarName).IsRequired();
            e.Property(x => x.Title).HasMaxLength(ExternalEvent.MaxTitle);
            e.Property(x => x.ColorHex).HasMaxLength(7);
            e.Property(x => x.Provider).HasConversion<string>().HasMaxLength(10);
            e.HasIndex(x => new { x.FamilyId, x.OwnerUserId, x.SourceKey }).IsUnique();
            e.HasIndex(x => new { x.FamilyId, x.StartsAt });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.OwnerUserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<CalendarFeed>(e =>
        {
            e.Property(x => x.TokenHash).HasMaxLength(64).IsRequired();
            e.HasIndex(x => x.TokenHash).IsUnique();
            e.HasIndex(x => new { x.FamilyId, x.UserId }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<ShareLink>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.TokenHash).HasMaxLength(64).IsRequired();
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasIndex(x => x.TokenHash).IsUnique();
            e.HasIndex(x => new { x.FamilyId, x.ExpiresAt });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Conversation>(e =>
        {
            e.Property(x => x.Title).HasMaxLength(80);
            e.HasIndex(x => new { x.FamilyId, x.UserId, x.UpdatedAt });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<ChatMessage>(e =>
        {
            e.Property(x => x.Role).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Content).HasMaxLength(ChatMessage.MaxLength).IsRequired();
            e.Property(x => x.ProposalIds).HasMaxLength(1000);
            e.HasIndex(x => new { x.ConversationId, x.CreatedAt });
            e.HasIndex(x => new { x.FamilyId, x.CreatedAt });
            e.HasOne<Conversation>().WithMany().HasForeignKey(x => x.ConversationId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Subscription>(e =>
        {
            e.Property(x => x.Source).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.ProductId).HasMaxLength(100);
            e.Property(x => x.StoreReference).HasMaxLength(1000);
            e.Property(x => x.TrialStoreReference).HasMaxLength(1000);
            e.HasIndex(x => x.FamilyId).IsUnique();
            e.HasIndex(x => new { x.Source, x.StoreReference });
            e.HasIndex(x => x.TrialStartedByUserId);
            e.HasIndex(x => x.ExpiresAt);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Referral>(e =>
        {
            e.HasIndex(x => x.ReferredFamilyId).IsUnique();
            e.HasIndex(x => new { x.ReferrerFamilyId, x.CreatedAt });
            e.HasIndex(x => x.ByUserId);

            // No foreign keys: a row outlives both families, so deleting an invited family does not free a place
            // under the inviter's yearly cap (otherwise fake families could be invited, deleted and invited again).
        });

        b.Entity<Hally.Domain.Privacy.ConsentRecord>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Action).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Mode).HasMaxLength(20);
            e.Property(x => x.TextVersion).HasMaxLength(20);
            e.HasIndex(x => x.UserId);
            e.HasIndex(x => new { x.FamilyId, x.ChildId });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<UsedOffer>(e =>
        {
            e.Property(x => x.IdentityHash).HasMaxLength(64);
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(20);
            e.HasIndex(x => new { x.Kind, x.IdentityHash }).IsUnique();
        });

        b.Entity<MessageThread>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Key).HasMaxLength(80).IsRequired();
            e.HasIndex(x => new { x.FamilyId, x.Key }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildBId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<ChildReadState>(e =>
        {
            e.HasKey(x => new { x.ThreadId, x.ChildId });
            e.HasOne<MessageThread>().WithMany().HasForeignKey(x => x.ThreadId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<AlbumPhoto>(e =>
        {
            e.HasIndex(x => x.MessageId).IsUnique();
            e.HasIndex(x => new { x.FamilyId, x.TakenAt });
            e.Property(x => x.ChildIds).HasDefaultValueSql("'{}'::uuid[]");
            // Deleting the chat message (or the chat, the sender's account, the family) takes the photo out of the album.
            e.HasOne<FamilyMessage>().WithMany().HasForeignKey(x => x.MessageId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.AddedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<FamilyMessage>(e =>
        {
            e.ToTable("family_messages");
            e.Property(x => x.Body).HasMaxLength(FamilyMessage.MaxLength).IsRequired();
            e.Property(x => x.PhotoKey).HasMaxLength(120);
            e.Property(x => x.PhotoContentType).HasMaxLength(40);
            e.Property(x => x.VoiceKey).HasMaxLength(120);
            e.Property(x => x.VoiceContentType).HasMaxLength(40);
            e.Property(x => x.VoiceWaveform).HasMaxLength(MessageVoice.WaveformBars);
            e.Property(x => x.VoiceTranscript).HasMaxLength(FamilyMessage.MaxTranscriptLength);
            e.HasIndex(x => new { x.ThreadId, x.CreatedAt });
            e.HasOne<MessageThread>().WithMany().HasForeignKey(x => x.ThreadId).OnDelete(DeleteBehavior.Cascade);
            // Deleting an account removes the person's messages too (right to erasure).
            e.HasOne<User>().WithMany().HasForeignKey(x => x.SenderUserId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.SenderChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<FamilyTask>().WithMany().HasForeignKey(x => x.TaskId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<CalendarEvent>().WithMany().HasForeignKey(x => x.EventId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<MessageReadState>(e =>
        {
            e.HasKey(x => new { x.ThreadId, x.UserId });
            e.HasOne<MessageThread>().WithMany().HasForeignKey(x => x.ThreadId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<ScreenTimeSession>(e =>
        {
            e.HasIndex(x => new { x.ChildId, x.StartedAt });
            // At most one running timer per child, even when both parents press Start at the same moment.
            e.HasIndex(x => x.ChildId).IsUnique().HasFilter("ended_at IS NULL").HasDatabaseName("ix_screen_time_sessions_running");
            e.HasIndex(x => x.EndedAt).HasFilter("ended_at IS NULL").HasDatabaseName("ix_screen_time_sessions_open");
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.StartedByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.EndedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Medication>(e =>
        {
            e.Property(x => x.Name).HasMaxLength(60).IsRequired();
            e.Property(x => x.Dose).HasMaxLength(40);
            e.Property(x => x.Notes).HasMaxLength(300);
            e.Property(x => x.ScheduleTimes).HasMaxLength(60);
            e.Property(x => x.UnitsPerDose).HasDefaultValue(1);
            e.HasIndex(x => new { x.FamilyId, x.Active });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<MedicationDose>(e =>
        {
            e.Property(x => x.Note).HasMaxLength(200);
            e.HasIndex(x => new { x.MedicationId, x.GivenAt });
            e.HasIndex(x => new { x.FamilyId, x.GivenAt });
            e.HasOne<Medication>().WithMany().HasForeignKey(x => x.MedicationId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.GivenByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<ShoppingItem>(e =>
        {
            e.Property(x => x.Text).HasMaxLength(ShoppingItem.MaxTextLength).IsRequired();
            e.Property(x => x.Quantity).HasMaxLength(ShoppingItem.MaxQuantityLength);
            e.HasIndex(x => new { x.FamilyId, x.CheckedAt });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.AddedByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CheckedByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.TakenByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ForPersonId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Expense>().WithMany().HasForeignKey(x => x.ExpenseId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<SleepEntry>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Note).HasMaxLength(200);
            e.HasIndex(x => new { x.ChildId, x.StartedAt });
            // One open sleep per child, even when both parents tap "asleep" at once.
            e.HasIndex(x => x.ChildId).IsUnique().HasFilter("ended_at IS NULL").HasDatabaseName("ix_sleep_entries_open");
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.StartedByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.EndedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Expense>(e =>
        {
            e.Property(x => x.Title).HasMaxLength(80);
            e.Property(x => x.Note).HasMaxLength(200);
            e.Property(x => x.Amount).HasPrecision(12, 2);
            e.Property(x => x.Category).HasConversion<string>().HasMaxLength(12);
            e.HasIndex(x => new { x.FamilyId, x.Date });
            e.HasIndex(x => x.RepeatOfId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<HealthProfile>(e =>
        {
            e.Property(x => x.BloodType).HasMaxLength(4);
            e.Property(x => x.Allergies).HasMaxLength(300);
            e.Property(x => x.Conditions).HasMaxLength(300);
            e.Property(x => x.Notes).HasMaxLength(300);
            e.Property(x => x.DoctorName).HasMaxLength(60);
            e.Property(x => x.DoctorPhone).HasMaxLength(30);
            e.HasIndex(x => x.ChildId).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<VaccineRecord>(e =>
        {
            e.ToTable("vaccines");
            e.Property(x => x.Name).HasMaxLength(60);
            e.Property(x => x.Note).HasMaxLength(200);
            e.Ignore(x => x.IsGiven);
            e.HasIndex(x => x.ChildId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<ElderCheckIn>(e =>
        {
            e.HasIndex(x => new { x.ChildId, x.Day }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<HelpCall>(e =>
        {
            e.HasIndex(x => new { x.FamilyId, x.CreatedAt });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.HandledByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Measurement>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(16);
            e.Property(x => x.Timing).HasConversion<string>().HasMaxLength(12);
            e.Property(x => x.Value).HasPrecision(6, 1);
            e.Property(x => x.Value2).HasPrecision(6, 1);
            e.Property(x => x.Note).HasMaxLength(200);
            e.HasIndex(x => new { x.ChildId, x.Kind, x.MeasuredAt });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.RecordedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<MeasurementRange>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(16);
            e.Property(x => x.Min).HasPrecision(6, 1);
            e.Property(x => x.Max).HasPrecision(6, 1);
            e.Property(x => x.Min2).HasPrecision(6, 1);
            e.Property(x => x.Max2).HasPrecision(6, 1);
            e.HasIndex(x => new { x.ChildId, x.Kind }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<GrowthMeasurement>(e =>
        {
            e.Property(x => x.HeightCm).HasPrecision(5, 1);
            e.Property(x => x.WeightKg).HasPrecision(6, 2);
            e.Property(x => x.HeadCm).HasPrecision(4, 1);
            e.HasIndex(x => new { x.ChildId, x.MeasuredOn });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<AppointmentQuestion>(e =>
        {
            e.Property(x => x.Text).HasMaxLength(200).IsRequired();
            e.HasIndex(x => x.AppointmentId);
            e.HasOne<HealthAppointment>().WithMany().HasForeignKey(x => x.AppointmentId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<EmergencyContact>(e =>
        {
            e.Property(x => x.Name).HasMaxLength(60).IsRequired();
            e.Property(x => x.Relation).HasMaxLength(30);
            e.Property(x => x.Phone).HasMaxLength(30).IsRequired();
            e.HasIndex(x => new { x.ChildId, x.Order });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<CareVisitPlan>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Note).HasMaxLength(80);
            e.HasIndex(x => x.ChildId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<CareVisitLog>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Note).HasMaxLength(200);
            e.HasIndex(x => new { x.ChildId, x.At });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<HealthAppointment>(e =>
        {
            e.Property(x => x.Doctor).HasMaxLength(60);
            e.Property(x => x.AfterNote).HasMaxLength(1000);
            e.HasIndex(x => x.EventId).IsUnique();
            e.HasIndex(x => x.ChildId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<CalendarEvent>().WithMany().HasForeignKey(x => x.EventId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Settlement>(e =>
        {
            e.Property(x => x.Amount).HasPrecision(12, 2);
            e.HasIndex(x => new { x.FamilyId, x.Date });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.PersonId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<CareCostSettings>(e =>
        {
            e.HasIndex(x => x.PersonId).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.PersonId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<DutyRule>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.AssigneeName).HasMaxLength(40);
            e.HasIndex(x => new { x.FamilyId, x.Weekday, x.Kind }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.AssigneeUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<DutyOverride>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.AssigneeName).HasMaxLength(40);
            e.HasIndex(x => new { x.FamilyId, x.Date, x.Kind }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.AssigneeUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<DutyDone>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.HasIndex(x => new { x.FamilyId, x.Date, x.Kind }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Habit>(e =>
        {
            e.Property(x => x.Title).HasMaxLength(60);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasIndex(x => x.FamilyId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<HabitCheck>(e =>
        {
            // Once per habit per day, even when both parents tap it.
            e.HasIndex(x => new { x.HabitId, x.Day }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Habit>().WithMany().HasForeignKey(x => x.HabitId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Chore>(e =>
        {
            e.Property(x => x.Title).HasMaxLength(60);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasIndex(x => x.FamilyId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Reward>(e =>
        {
            e.Property(x => x.Title).HasMaxLength(60);
            e.HasIndex(x => x.FamilyId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<PointEntry>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Title).HasMaxLength(60);
            e.HasIndex(x => new { x.ChildId, x.CreatedAt });
            // A chore counts once per child per day, even when both parents tick it.
            e.HasIndex(x => new { x.ChoreId, x.ChildId, x.Day }).IsUnique().HasFilter("chore_id IS NOT NULL").HasDatabaseName("ix_point_entries_chore_day");
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Chore>().WithMany().HasForeignKey(x => x.ChoreId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<Reward>().WithMany().HasForeignKey(x => x.RewardId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
            // A habit gives one cherry per day; the streak bonus comes once a day.
            e.HasIndex(x => new { x.HabitId, x.Day }).IsUnique().HasFilter("habit_id IS NOT NULL").HasDatabaseName("ix_point_entries_habit_day");
            e.HasIndex(x => new { x.ChildId, x.Day }).IsUnique().HasFilter("kind = 'Bonus'").HasDatabaseName("ix_point_entries_bonus_day");
            e.HasOne<Habit>().WithMany().HasForeignKey(x => x.HabitId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.ChildMode.ChildDevice>(e =>
        {
            e.Property(x => x.TokenHash).HasMaxLength(64).IsRequired();
            e.Property(x => x.Name).HasMaxLength(60);
            e.Property(x => x.PushToken).HasMaxLength(4096);
            e.Property(x => x.VoipToken).HasMaxLength(200);
            e.Property(x => x.Platform).HasMaxLength(10);
            e.HasIndex(x => x.TokenHash).IsUnique();
            e.HasIndex(x => x.ChildId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Calls.Call>(e =>
        {
            e.Property(x => x.CallerIdentity).HasMaxLength(40).IsRequired();
            e.Property(x => x.CalleeIdentity).HasMaxLength(40);
            e.Property(x => x.Invited).HasDefaultValueSql("'{}'::text[]");
            e.Property(x => x.InCall).HasDefaultValueSql("'{}'::text[]");
            e.Property(x => x.Declined).HasDefaultValueSql("'{}'::text[]");
            e.Ignore(x => x.IsOpen);
            e.Ignore(x => x.RoomName);
            e.Ignore(x => x.DurationSeconds);
            e.HasIndex(x => new { x.FamilyId, x.CreatedAt });
            e.HasIndex(x => new { x.Status, x.CreatedAt });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.ChildMode.PairingCode>(e =>
        {
            e.Property(x => x.CodeHash).HasMaxLength(64).IsRequired();
            e.HasIndex(x => x.CodeHash);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.ChildMode.ChildClaim>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            // Two approvals at once (a double tap, both parents): only the first may credit the cherries.
            e.Property(x => x.Status).HasConversion<string>().HasMaxLength(10).IsConcurrencyToken();
            e.Property(x => x.Title).HasMaxLength(60);
            e.HasIndex(x => new { x.FamilyId, x.Status });
            // One open or approved claim per item per child per day (a rejected one can be tried again).
            e.HasIndex(x => new { x.ChildId, x.ItemId, x.Day }).IsUnique().HasFilter("status <> 'Rejected'").HasDatabaseName("ix_child_claims_item_day");
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.DecidedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Approvals.PendingChange>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(20);
            // Both parents tapping "Onayla" at once: only the first may run the change.
            e.Property(x => x.Status).HasConversion<string>().HasMaxLength(10).IsConcurrencyToken();
            e.Property(x => x.Title).HasMaxLength(Hally.Domain.Approvals.PendingChange.MaxTitle);
            e.Property(x => x.Payload).HasColumnType("jsonb");
            e.HasIndex(x => new { x.FamilyId, x.Status });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.RequestedByUserId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.DecidedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.ChildMode.ScreenUsage>(e =>
        {
            e.HasIndex(x => new { x.ChildId, x.Day }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.ChildMode.ChildSite>(e =>
        {
            e.Property(x => x.Domain).HasMaxLength(Hally.Domain.ChildMode.ChildSite.MaxDomainLength);
            e.HasIndex(x => new { x.ChildId, x.Domain }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.ChildMode.ChildApp>(e =>
        {
            e.Property(x => x.Package).HasMaxLength(Hally.Domain.ChildMode.ChildApp.MaxPackageLength);
            e.Property(x => x.Label).HasMaxLength(Hally.Domain.ChildMode.ChildApp.MaxLabelLength);
            e.Property(x => x.Rule).HasConversion<string>().HasMaxLength(10);
            e.HasIndex(x => new { x.ChildId, x.Package }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.ChildMode.ScreenCode>(e =>
        {
            e.Property(x => x.Code).HasMaxLength(6).IsRequired();
            e.HasIndex(x => new { x.ChildId, x.Day, x.Serial }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.ChildMode.ScreenBonus>(e =>
        {
            e.Property(x => x.Source).HasConversion<string>().HasMaxLength(10);
            e.HasIndex(x => new { x.ChildId, x.Day });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<StudySession>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Note).HasMaxLength(120);
            e.HasIndex(x => new { x.ChildId, x.StartedAt });
            e.HasIndex(x => x.ExamId);
            e.HasOne<Hally.Domain.School.Exam>().WithMany().HasForeignKey(x => x.ExamId).OnDelete(DeleteBehavior.SetNull);
            // At most one running homework/reading timer per child.
            e.HasIndex(x => x.ChildId).IsUnique().HasFilter("ended_at IS NULL").HasDatabaseName("ix_study_sessions_running");
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.StartedByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.EndedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<FeedingEntry>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Side).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Food).HasMaxLength(80);
            e.Property(x => x.Note).HasMaxLength(200);
            e.HasIndex(x => new { x.ChildId, x.At });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<DiaperEntry>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Note).HasMaxLength(200);
            e.HasIndex(x => new { x.ChildId, x.At });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<NightRota>(e =>
        {
            e.Property(x => x.Mode).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.People).HasDefaultValueSql("'{}'::uuid[]");
            e.Property(x => x.ByDay).HasDefaultValueSql("'{}'::uuid[]");
            e.HasIndex(x => x.FamilyId).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<NightRotaSwap>(e =>
        {
            e.HasIndex(x => new { x.FamilyId, x.Night }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Care.CaregiverHandover>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(20);
            e.HasIndex(x => new { x.FamilyId, x.CaregiverUserId, x.Kind, x.ItemId }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CaregiverUserId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ToUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Care.FormerCaregiver>(e =>
        {
            e.Property(x => x.DisplayName).HasMaxLength(80).IsRequired();
            e.Property(x => x.ChildIds).HasDefaultValueSql("'{}'::uuid[]");
            e.HasIndex(x => new { x.FamilyId, x.UserId }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Care.CaregiverNote>(e =>
        {
            e.Property(x => x.ByName).HasMaxLength(80);
            e.Property(x => x.Routines).HasMaxLength(Hally.Domain.Care.CaregiverNote.MaxField);
            e.Property(x => x.Watch).HasMaxLength(Hally.Domain.Care.CaregiverNote.MaxField);
            e.Property(x => x.Tips).HasMaxLength(Hally.Domain.Care.CaregiverNote.MaxField);
            e.HasIndex(x => new { x.ChildId, x.ByUserId }).IsUnique();
            e.HasIndex(x => x.FamilyId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Care.HandoffReport>(e =>
        {
            e.Property(x => x.SummaryJson).HasColumnType("jsonb");
            e.Property(x => x.Note).HasMaxLength(Hally.Domain.Care.HandoffReport.MaxNote);
            e.Property(x => x.PhotoKey).HasMaxLength(120);
            e.Property(x => x.PhotoContentType).HasMaxLength(40);
            e.HasIndex(x => new { x.ChildId, x.Day, x.ByUserId }).IsUnique();
            e.HasIndex(x => new { x.FamilyId, x.Day });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ThankedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.School.SchoolPlan>(e =>
        {
            e.Property(x => x.BellTimesJson).HasColumnType("jsonb");
            e.Property(x => x.DailyItemsJson).HasColumnType("jsonb");
            e.Ignore(x => x.BellTimes);
            e.Ignore(x => x.DailyItems);
            e.HasIndex(x => x.FamilyId).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.School.SchoolBreak>(e =>
        {
            e.Property(x => x.Title).HasMaxLength(40);
            e.HasIndex(x => new { x.FamilyId, x.To });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.School.Lesson>(e =>
        {
            e.Property(x => x.Subject).HasMaxLength(Hally.Domain.School.Exam.MaxSubject);
            e.Property(x => x.ItemsJson).HasColumnType("jsonb");
            e.Ignore(x => x.Items);
            e.HasIndex(x => new { x.ChildId, x.Weekday, x.Period }).IsUnique();
            e.HasIndex(x => x.FamilyId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Tips.TipDismissal>(e =>
        {
            e.Property(x => x.Key).HasMaxLength(Hally.Domain.Tips.TipDismissal.MaxKey);
            e.HasIndex(x => new { x.UserId, x.FamilyId, x.Key }).IsUnique();
            e.HasIndex(x => x.FamilyId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.School.BagCheck>(e =>
        {
            e.Property(x => x.Packed).HasDefaultValueSql("'{}'::text[]");
            e.HasIndex(x => new { x.ChildId, x.Day }).IsUnique();
            e.HasIndex(x => x.Day);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ReadyByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<EventRide>(e =>
        {
            e.Property(x => x.Leg).HasConversion<string>().HasMaxLength(10);
            e.HasIndex(x => new { x.EventId, x.Day, x.Leg }).IsUnique();
            e.HasIndex(x => new { x.FamilyId, x.Day });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<CalendarEvent>().WithMany().HasForeignKey(x => x.EventId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.AssignedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Vault.VaultDocument>(e =>
        {
            e.Property(x => x.Title).HasMaxLength(Hally.Domain.Vault.VaultDocument.MaxTitle);
            e.Property(x => x.Note).HasMaxLength(Hally.Domain.Vault.VaultDocument.MaxNote);
            e.Property(x => x.Category).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.CaregiverIds).HasDefaultValueSql("'{}'::uuid[]");
            e.HasIndex(x => x.FamilyId);
            e.HasIndex(x => x.ExpiresOn);
            e.HasMany(x => x.Files).WithOne().HasForeignKey(x => x.DocumentId).OnDelete(DeleteBehavior.Cascade);
            e.Navigation(x => x.Files).AutoInclude();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Vault.VaultFile>(e =>
        {
            e.Property(x => x.StorageKey).HasMaxLength(200);
            e.Property(x => x.ContentType).HasMaxLength(50);
        });

        b.Entity<PrepTemplate>(e =>
        {
            e.Property(x => x.Title).HasMaxLength(PrepTemplate.MaxTitle);
            e.Property(x => x.Emoji).HasMaxLength(PrepTemplate.MaxEmoji);
            e.Property(x => x.Keyword).HasMaxLength(PrepTemplate.MaxKeyword);
            e.Property(x => x.Items).HasDefaultValueSql("'{}'::text[]");
            e.Property(x => x.EventIds).HasDefaultValueSql("'{}'::uuid[]");
            e.HasIndex(x => x.FamilyId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<PrepList>(e =>
        {
            e.Property(x => x.Title).HasMaxLength(PrepTemplate.MaxTitle);
            e.Property(x => x.Emoji).HasMaxLength(PrepTemplate.MaxEmoji);
            e.Property(x => x.ChildIds).HasDefaultValueSql("'{}'::uuid[]");
            e.Ignore(x => x.Complete);
            e.HasIndex(x => new { x.FamilyId, x.Day });
            e.HasIndex(x => new { x.TemplateId, x.EventId, x.Day }).IsUnique().HasFilter("event_id IS NOT NULL");
            e.HasMany(x => x.Items).WithOne().HasForeignKey(x => x.ListId).OnDelete(DeleteBehavior.Cascade);
            e.Navigation(x => x.Items).AutoInclude();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<PrepTemplate>().WithMany().HasForeignKey(x => x.TemplateId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<CalendarEvent>().WithMany().HasForeignKey(x => x.EventId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<PrepItem>(e =>
        {
            e.Property(x => x.Text).HasMaxLength(PrepTemplate.MaxItemLength);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.DoneByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.DoneByChildId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<SpecialDay>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Title).HasMaxLength(SpecialDay.MaxTitle);
            e.HasIndex(x => new { x.FamilyId, x.Month, x.Day });
            e.HasIndex(x => new { x.Month, x.Day });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Expecting.Pregnancy>(e =>
        {
            e.Property(x => x.Nickname).HasMaxLength(Hally.Domain.Expecting.Pregnancy.MaxNickname);
            e.HasIndex(x => new { x.FamilyId, x.CarrierUserId });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CarrierUserId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.BornChildId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Expecting.PregnancyKick>(e =>
        {
            e.Property(x => x.Note).HasMaxLength(Hally.Domain.Expecting.PregnancyKick.MaxNote);
            e.HasIndex(x => new { x.PregnancyId, x.At });
            e.HasOne<Hally.Domain.Expecting.Pregnancy>().WithMany().HasForeignKey(x => x.PregnancyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Expecting.PregnancyMemory>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Title).HasMaxLength(Hally.Domain.Expecting.PregnancyMemory.MaxTitle);
            e.Property(x => x.Note).HasMaxLength(Hally.Domain.Expecting.PregnancyKick.MaxNote);
            e.HasIndex(x => new { x.PregnancyId, x.On });
            e.HasOne<Hally.Domain.Expecting.Pregnancy>().WithMany().HasForeignKey(x => x.PregnancyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Hally.Domain.Expecting.PregnancyKick>().WithMany().HasForeignKey(x => x.KickId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Expecting.PregnancyCheckup>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Title).HasMaxLength(Hally.Domain.Expecting.PregnancyCheckup.MaxTitle);
            e.Property(x => x.Doctor).HasMaxLength(Hally.Domain.Expecting.PregnancyCheckup.MaxDoctor);
            e.Property(x => x.Place).HasMaxLength(Hally.Domain.Expecting.PregnancyCheckup.MaxPlace);
            e.Property(x => x.Result).HasMaxLength(Hally.Domain.Expecting.PregnancyCheckup.MaxResult);
            e.HasIndex(x => new { x.PregnancyId, x.At });
            e.HasOne<Hally.Domain.Expecting.Pregnancy>().WithMany().HasForeignKey(x => x.PregnancyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.DriverUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Expecting.PregnancyCheckupQuestion>(e =>
        {
            e.Property(x => x.Text).HasMaxLength(Hally.Domain.Expecting.PregnancyCheckupQuestion.MaxText);
            e.HasIndex(x => x.CheckupId);
            e.HasOne<Hally.Domain.Expecting.PregnancyCheckup>().WithMany().HasForeignKey(x => x.CheckupId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Expecting.PregnancyPrepItem>(e =>
        {
            e.Property(x => x.List).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Section).HasConversion<string>().HasMaxLength(20);
            e.Property(x => x.Text).HasMaxLength(Hally.Domain.Expecting.PregnancyPrepItem.MaxText);
            e.HasIndex(x => new { x.PregnancyId, x.List, x.Position });
            e.HasOne<Hally.Domain.Expecting.Pregnancy>().WithMany().HasForeignKey(x => x.PregnancyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.AssigneeUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.DoneByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Expecting.PregnancyHelp>(e =>
        {
            e.Property(x => x.Text).HasMaxLength(Hally.Domain.Expecting.PregnancyHelp.MaxText);
            e.HasIndex(x => x.PregnancyId);
            e.HasOne<Hally.Domain.Expecting.Pregnancy>().WithMany().HasForeignKey(x => x.PregnancyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ClaimedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Expecting.PregnancyNameVote>(e =>
        {
            e.ToTable("pregnancy_name_votes");
            e.Property(x => x.Name).HasMaxLength(Hally.Domain.Expecting.BabyName.MaxLength);
            e.Property(x => x.Key).HasMaxLength(Hally.Domain.Expecting.BabyName.MaxLength);
            e.HasIndex(x => new { x.PregnancyId, x.UserId, x.Baby, x.Key }).IsUnique();
            e.HasIndex(x => new { x.PregnancyId, x.Baby, x.Key });
            e.HasOne<Hally.Domain.Expecting.Pregnancy>().WithMany().HasForeignKey(x => x.PregnancyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Expecting.PregnancyNameAdded>(e =>
        {
            e.ToTable("pregnancy_names_added");
            e.Property(x => x.Name).HasMaxLength(Hally.Domain.Expecting.BabyName.MaxLength);
            e.Property(x => x.Key).HasMaxLength(Hally.Domain.Expecting.BabyName.MaxLength);
            e.HasIndex(x => new { x.PregnancyId, x.Baby, x.Key }).IsUnique();
            e.HasOne<Hally.Domain.Expecting.Pregnancy>().WithMany().HasForeignKey(x => x.PregnancyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.AddedByUserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Expecting.PregnancyFeeling>(e =>
        {
            e.Property(x => x.Feeling).HasConversion<string>().HasMaxLength(20);
            e.HasIndex(x => new { x.PregnancyId, x.Day }).IsUnique();
            e.HasIndex(x => x.Day);
            e.HasOne<Hally.Domain.Expecting.Pregnancy>().WithMany().HasForeignKey(x => x.PregnancyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.School.Exam>(e =>
        {
            e.Property(x => x.Subject).HasMaxLength(Hally.Domain.School.Exam.MaxSubject);
            e.Property(x => x.Topics).HasMaxLength(Hally.Domain.School.Exam.MaxTopics);
            e.Property(x => x.Slot).HasMaxLength(Hally.Domain.School.Exam.MaxSlot);
            e.Property(x => x.Outcome).HasConversion<string>().HasMaxLength(10);
            // Saving the result twice at once must not give its cherries twice.
            e.Property(x => x.Cherries).IsConcurrencyToken();
            e.Ignore(x => x.HasResult);
            e.Ignore(x => x.StudyWindow);
            e.HasIndex(x => new { x.FamilyId, x.Date });
            e.HasIndex(x => new { x.ChildId, x.Date });
            e.HasIndex(x => x.EventId).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<CalendarEvent>().WithMany().HasForeignKey(x => x.EventId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ResultByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Mood.MoodCheck>(e =>
        {
            e.Property(x => x.Mood).HasConversion<string>().HasMaxLength(10);
            e.HasIndex(x => new { x.ChildId, x.Day }).IsUnique();
            e.HasIndex(x => x.Day);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Activities.FamilyActivity>(e =>
        {
            e.Property(x => x.Title).HasMaxLength(60);
            e.Property(x => x.Emoji).HasMaxLength(8);
            e.Property(x => x.Place).HasConversion<string>().HasMaxLength(10);
            e.HasIndex(x => x.FamilyId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Goals.FamilyGoal>(e =>
        {
            e.Property(x => x.RewardTitle).HasMaxLength(60);
            e.Property(x => x.RewardEmoji).HasMaxLength(8);
            e.Ignore(x => x.WeekEnd);
            e.HasIndex(x => new { x.FamilyId, x.WeekStart }).IsUnique();
            e.HasIndex(x => x.WeekStart);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.ByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Bedtime.BedtimeRoutine>(e =>
        {
            e.Property(x => x.StepsJson).HasColumnType("jsonb");
            e.Ignore(x => x.Steps);
            e.HasIndex(x => x.ChildId).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Bedtime.BedtimeRun>(e =>
        {
            // A double tap on the last step must not give the cherries twice.
            e.Property(x => x.Done).IsConcurrencyToken();
            e.HasIndex(x => new { x.ChildId, x.Evening }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Asks.AskPreset>(e =>
        {
            e.Property(x => x.Emoji).HasMaxLength(8);
            e.Property(x => x.Title).HasMaxLength(40);
            e.Property(x => x.Question).HasMaxLength(40);
            e.Property(x => x.OptionsJson).HasColumnType("jsonb");
            e.Ignore(x => x.Options);
            e.HasIndex(x => new { x.FamilyId, x.Order }).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Asks.ChildAsk>(e =>
        {
            e.Property(x => x.AppPackage).HasMaxLength(Hally.Domain.ChildMode.ChildApp.MaxPackageLength);
            e.Property(x => x.Emoji).HasMaxLength(8);
            e.Property(x => x.Title).HasMaxLength(60);
            e.Property(x => x.Detail).HasMaxLength(40);
            e.Property(x => x.Note).HasMaxLength(140);
            e.Property(x => x.Status).HasConversion<string>().HasMaxLength(10);
            e.HasIndex(x => new { x.ChildId, x.Day });
            e.HasIndex(x => new { x.FamilyId, x.Day });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.AnsweredByUserId).OnDelete(DeleteBehavior.SetNull);
            e.HasOne<Hally.Domain.Asks.AskPreset>().WithMany().HasForeignKey(x => x.PresetId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Location.LocationShare>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.HasIndex(x => new { x.FamilyId, x.Kind, x.SubjectId }).IsUnique();
            e.HasIndex(x => x.Until).HasFilter("enabled AND until IS NOT NULL");
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Hally.Domain.Location.Place>().WithMany().HasForeignKey(x => x.PlaceId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Location.Place>(e =>
        {
            e.Property(x => x.Name).HasMaxLength(40);
            e.Property(x => x.Emoji).HasMaxLength(16);
            e.HasIndex(x => x.FamilyId);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        b.Entity<Hally.Domain.Location.PlaceVisit>(e =>
        {
            e.Property(x => x.Kind).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.Transition).HasConversion<string>().HasMaxLength(10);
            e.HasIndex(x => new { x.FamilyId, x.At });
            e.HasIndex(x => x.At);
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Hally.Domain.Location.Place>().WithMany().HasForeignKey(x => x.PlaceId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Allowance.AllowancePlan>(e =>
        {
            e.Property(x => x.RateAmount).HasPrecision(10, 2);
            e.Property(x => x.Currency).HasMaxLength(3);
            e.Property(x => x.GoalTitle).HasMaxLength(40);
            e.Property(x => x.GoalEmoji).HasMaxLength(8);
            e.HasIndex(x => x.ChildId).IsUnique();
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Hally.Domain.Allowance.AllowanceRequest>(e =>
        {
            e.Property(x => x.Amount).HasPrecision(12, 2);
            e.Property(x => x.Currency).HasMaxLength(3);
            e.Property(x => x.Status).HasConversion<string>().HasMaxLength(10).IsConcurrencyToken();
            e.HasIndex(x => new { x.ChildId, x.Status });
            e.HasIndex(x => new { x.FamilyId, x.Status });
            e.HasOne<Family>().WithMany().HasForeignKey(x => x.FamilyId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<Child>().WithMany().HasForeignKey(x => x.ChildId).OnDelete(DeleteBehavior.Cascade);
            e.HasOne<User>().WithMany().HasForeignKey(x => x.DecidedByUserId).OnDelete(DeleteBehavior.SetNull);
        });

        // Ids are generated by the domain, so EF must insert (not update) new children of tracked aggregates.
        foreach (var type in b.Model.GetEntityTypes().Where(t => typeof(Entity).IsAssignableFrom(t.ClrType)))
        {
            b.Entity(type.ClrType).Property(nameof(Entity.Id)).ValueGeneratedNever();
        }
    }
}

/// <summary>Stored response of a state-changing POST, keyed by caller scope and Idempotency-Key.</summary>
public class IdempotencyRecord
{
    public string Scope { get; set; } = default!;
    public string Key { get; set; } = default!;
    public string RequestHash { get; set; } = default!;
    public int StatusCode { get; set; }
    public string? ResponseBody { get; set; }
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.UtcNow;
}
