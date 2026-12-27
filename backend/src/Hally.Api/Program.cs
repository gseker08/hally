using System.Text.Json.Serialization;
using System.Threading.RateLimiting;
using FluentValidation;
using FluentValidation.AspNetCore;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Assistant;
using Hally.Api.Features.Billing;
using Hally.Api.Features.Captures;
using Hally.Api.Features.Demo;
using Hally.Api.Features.Notifications;
using Hally.Api.Features.Proposals;
using Hally.Infrastructure.Ai;
using Hally.Infrastructure.Analytics;
using Hally.Infrastructure.Persistence;
using Hally.Infrastructure.Storage;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.HttpOverrides;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;

var builder = WebApplication.CreateBuilder(args);

builder.AddHallyErrorMonitoring();
builder.WebHost.ConfigureKestrel(o => o.AddServerHeader = false); // do not advertise the server software
builder.AddHallyLogging();

builder.Services.Configure<AppOptions>(builder.Configuration.GetSection(AppOptions.Section));
builder.Services.Configure<ExternalAuthOptions>(builder.Configuration.GetSection(ExternalAuthOptions.Section));
var jwt = builder.Configuration.GetSection(JwtOptions.Section).Get<JwtOptions>() ?? new JwtOptions();
if (jwt.SigningKey.Length < 32)
{
    throw new InvalidOperationException("Jwt:SigningKey must be at least 32 characters. Set it via environment (Jwt__SigningKey).");
}

builder.Services.Configure<JwtOptions>(builder.Configuration.GetSection(JwtOptions.Section));
builder.Services.Configure<AiOptions>(builder.Configuration.GetSection(AiOptions.Section));
builder.Services.Configure<StorageOptions>(builder.Configuration.GetSection(StorageOptions.Section));

var connectionString = builder.Configuration.GetConnectionString("Hally")
                       ?? throw new InvalidOperationException("ConnectionStrings:Hally is not configured.");
// PostgreSQL accepts 100 connections and so does Npgsql's pool by default; a burst then failed with "too many clients".
// With a smaller pool the extra requests wait a moment instead, and backups and psql still get in.
var connection = new Npgsql.NpgsqlConnectionStringBuilder(connectionString);
connection.MaxPoolSize = Math.Min(connection.MaxPoolSize, 60);
connectionString = connection.ConnectionString;
builder.Services.AddDbContext<HallyDbContext>(o => o.UseNpgsql(connectionString).UseSnakeCaseNamingConvention());

builder.Services.AddSingleton(TimeProvider.System);
builder.Services.AddSingleton(sp => new Hally.Api.Features.ChildMode.PairGuard(
    sp.GetRequiredService<IConfiguration>().GetValue("ChildMode:PairFailuresPer10MinutesGlobal", 200)));
builder.Services.AddSingleton(sp => new DemoGuard(sp.GetRequiredService<IConfiguration>().GetValue("Demo:ScansPerHourGlobal", 100)));
builder.Services.AddHttpContextAccessor();
builder.Services.AddScoped<IAnalytics, DbAnalytics>();
builder.Services.AddScoped<TokenService>();
builder.Services.AddSingleton<IExternalIdentityVerifier, GoogleIdentityVerifier>();
builder.Services.AddSingleton<IExternalIdentityVerifier, AppleIdentityVerifier>();
builder.Services.AddSingleton<IExternalIdentityVerifier, DevIdentityVerifier>();
builder.Services.AddHttpClient<IVisionModel, OpenAiCompatibleVisionModel>();
builder.Services.AddHttpClient<IChatModel, OpenAiCompatibleChatModel>();
builder.Services.AddHttpClient<ITranscriber, OpenAiCompatibleTranscriber>();
builder.Services.AddMemoryCache();
builder.Services.Configure<Hally.Api.Features.Activities.WeatherOptions>(builder.Configuration.GetSection(Hally.Api.Features.Activities.WeatherOptions.Section));
builder.Services.AddSingleton<Hally.Api.Features.Activities.PlaceDirectory>();
builder.Services.AddHttpClient<Hally.Api.Features.Activities.IWeatherService, Hally.Api.Features.Activities.MetNorwayWeather>((sp, c) =>
    {
        c.Timeout = TimeSpan.FromSeconds(4);
        c.DefaultRequestHeaders.UserAgent.ParseAdd(sp.GetRequiredService<Microsoft.Extensions.Options.IOptions<Hally.Api.Features.Activities.WeatherOptions>>().Value.UserAgent);
    })
    .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AutomaticDecompression = System.Net.DecompressionMethods.All });
builder.Services.AddScoped<AssistantService>();
builder.Services.AddSingleton<IDocumentStore, EncryptedFileDocumentStore>();
builder.Services.AddSingleton<AiImageShrinker>();
builder.Services.AddScoped<ExtractionService>();
builder.Services.AddScoped<ProposalEngine>();
builder.Services.Configure<PushOptions>(builder.Configuration.GetSection(PushOptions.Section));
builder.Services.Configure<Hally.Api.Features.Calls.CallOptions>(builder.Configuration.GetSection(Hally.Api.Features.Calls.CallOptions.Section));
if (string.IsNullOrEmpty(builder.Configuration["Push:FcmProjectId"]))
{
    builder.Services.AddSingleton<IPushSender, LoggingPushSender>();
}
else
{
    builder.Services.AddHttpClient<IPushSender, FcmPushSender>();
}

builder.Services.Configure<ApnsOptions>(builder.Configuration.GetSection(ApnsOptions.Section));
if (builder.Configuration.GetSection(ApnsOptions.Section).Get<ApnsOptions>()?.Configured == true)
{
    builder.Services.AddHttpClient<IVoipPushSender, ApnsVoipPushSender>();
}
else
{
    builder.Services.AddSingleton<IVoipPushSender, LoggingVoipPushSender>();
}

builder.Services.Configure<BillingOptions>(builder.Configuration.GetSection(BillingOptions.Section));
builder.Services.AddScoped<EntitlementService>();
builder.Services.AddScoped<SubscriptionUpdater>();
builder.Services.AddScoped<StoreVerification>();
builder.Services.AddSingleton<SandboxStoreVerifier>();
builder.Services.AddHttpClient<AppStoreVerifier>();
builder.Services.AddHttpClient<GooglePlayVerifier>();
builder.Services.AddTransient<IStoreVerifier>(sp => sp.GetRequiredService<AppStoreVerifier>());
builder.Services.AddTransient<IStoreVerifier>(sp => sp.GetRequiredService<GooglePlayVerifier>());

builder.Services.Configure<Hally.Api.Features.Privacy.PrivacyOptions>(builder.Configuration.GetSection(Hally.Api.Features.Privacy.PrivacyOptions.Section));
builder.Services.AddScoped<Hally.Api.Features.Privacy.AccountService>();
builder.Services.AddScoped<Hally.Api.Features.Care.CaregiverDepartures>();

builder.Services.AddHallyJobs(builder.Configuration, connectionString);

builder.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme).AddJwtBearer(o =>
{
    o.MapInboundClaims = false;
    o.TokenValidationParameters = new TokenValidationParameters
    {
        ValidIssuer = jwt.Issuer,
        ValidAudience = jwt.Audience,
        IssuerSigningKey = TokenService.KeyFrom(jwt),
        NameClaimType = "sub",
        ClockSkew = TimeSpan.FromSeconds(30),
    };
    // SignalR over WebSockets cannot send an Authorization header, so the hub takes the token from the query string.
    // Only for hub paths; request logging records the path without the query string.
    o.Events = new JwtBearerEvents
    {
        OnMessageReceived = ctx =>
        {
            if (ctx.HttpContext.Request.Path.StartsWithSegments("/hubs") && ctx.Request.Query["access_token"] is { Count: > 0 } token)
            {
                ctx.Token = token;
            }

            return Task.CompletedTask;
        },
        // A deleted account's token stops working at once, not when it expires.
        OnTokenValidated = async ctx =>
        {
            if (!Guid.TryParse(ctx.Principal?.FindFirst("sub")?.Value, out var userId)) return;
            var services = ctx.HttpContext.RequestServices;
            if (!await services.GetRequiredService<LiveAccounts>().ExistsAsync(services.GetRequiredService<Hally.Infrastructure.Persistence.HallyDbContext>(), userId, ctx.HttpContext.RequestAborted))
            {
                ctx.Fail("account deleted");
            }
        },
    };
});
builder.Services.AddSingleton<LiveAccounts>();
builder.Services.AddAuthentication().AddScheme<Microsoft.AspNetCore.Authentication.AuthenticationSchemeOptions, ChildDeviceAuthHandler>(ChildDeviceAuth.Scheme, null);
builder.Services.AddScoped<IAuthorizationHandler, FamilyMemberHandler>();
builder.Services.AddAuthorizationBuilder()
    .AddPolicy(Policies.FamilyMember, p => p.RequireAuthenticatedUser().AddRequirements(new FamilyMemberRequirement()))
    .AddPolicy(ChildDeviceAuth.Policy, p => p.AddAuthenticationSchemes(ChildDeviceAuth.Scheme).RequireClaim(ChildDeviceAuth.ChildIdClaim))
    .AddPolicy(ChildDeviceAuth.ChildOnlyPolicy, p => p.AddAuthenticationSchemes(ChildDeviceAuth.Scheme)
        .RequireClaim(ChildDeviceAuth.ChildIdClaim).RequireClaim(ChildDeviceAuth.KindClaim, nameof(Hally.Domain.Families.CareKind.Child)));

builder.Services.AddControllers(o => o.Filters.Add<DateRangeFilter>()).AddJsonOptions(o => o.JsonSerializerOptions.Converters.Add(new JsonStringEnumConverter()));
builder.Services.AddFluentValidationAutoValidation();
builder.Services.AddSignalR().AddJsonProtocol(o => o.PayloadSerializerOptions.Converters.Add(new JsonStringEnumConverter()));
builder.Services.AddScoped<Hally.Api.Features.Messages.ChatRealtime>();
builder.Services.AddValidatorsFromAssemblyContaining<Program>();
builder.Services.AddProblemDetails();
builder.Services.AddExceptionHandler<ProblemExceptionHandler>();
builder.Services.AddEndpointsApiExplorer();
builder.Services.AddSwaggerGen(o =>
{
    o.SwaggerDoc("v1", new() { Title = $"{builder.Configuration["App:Name"] ?? "Hally"} API", Version = "v1" });
    // Two features have a SendMessageRequest; full names keep the schema ids apart (the document failed with 500).
    o.CustomSchemaIds(t => t.FullName?.Replace("+", "."));
});
builder.Services.AddRateLimiter(o =>
{
    o.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    o.AddHallyLimits(builder.Configuration); // flood protection for every endpoint + sign-in (Common/RateLimits.cs)
    // Anonymous demo scans call the paid AI provider: a few per client per hour.
    // An IPv6 /64 counts as one client (one connection can use any address in it); DemoGuard adds a server-wide cap.
    o.AddPolicy(DemoController.RateLimitPolicy, ctx => RateLimitPartition.GetFixedWindowLimiter(
        Hally.Api.Features.ChildMode.PairGuard.ClientKey(ctx.Connection.RemoteIpAddress),
        _ => new FixedWindowRateLimiterOptions
        {
            PermitLimit = builder.Configuration.GetValue("Demo:ScansPerHour", 5),
            Window = TimeSpan.FromHours(1),
            QueueLimit = 0,
        }));

    // Guessing a child pairing code: a few tries per address (an IPv6 /64 counts as one address, since one
    // connection can use any address in it). PairGuard adds a server-wide cap on wrong codes.
    o.AddPolicy(Hally.Api.Features.ChildMode.ChildController.PairRateLimit, ctx => RateLimitPartition.GetFixedWindowLimiter(
        Hally.Api.Features.ChildMode.PairGuard.ClientKey(ctx.Connection.RemoteIpAddress),
        _ => new FixedWindowRateLimiterOptions
        {
            PermitLimit = builder.Configuration.GetValue("ChildMode:PairAttemptsPer10Minutes", 10),
            Window = TimeSpan.FromMinutes(10),
            QueueLimit = 0,
        }));

    // Fair use for chat: per signed-in user.
    o.AddPolicy(AssistantController.RateLimitPolicy, ctx => RateLimitPartition.GetFixedWindowLimiter(
        ctx.User.FindFirst("sub")?.Value ?? ctx.Connection.RemoteIpAddress?.ToString() ?? "unknown",
        _ => new FixedWindowRateLimiterOptions
        {
            PermitLimit = builder.Configuration.GetValue("Assistant:MessagesPerHour", 60),
            Window = TimeSpan.FromHours(1),
            QueueLimit = 0,
        }));
});
builder.Services.AddHealthChecks().AddNpgSql(connectionString, name: "postgres", tags: ["ready"]);

// Behind a reverse proxy (Caddy in deploy/docker-compose.prod.yml) the client IP and https scheme arrive in
// X-Forwarded-* headers. Only trust them when the API is reachable through the proxy alone.
if (builder.Configuration.GetValue<bool>("ReverseProxy:TrustForwardedHeaders"))
{
    builder.Services.Configure<ForwardedHeadersOptions>(o =>
    {
        o.ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
        o.KnownIPNetworks.Clear(); // the proxy's container address is not known in advance
        o.KnownProxies.Clear();
    });
}

var app = builder.Build();

if (app.Configuration.GetValue<bool>("ReverseProxy:TrustForwardedHeaders"))
{
    app.UseForwardedHeaders(); // first, so logging and the per-IP demo rate limit see the real client
}

app.UseCorrelationId();
app.UseHallyRequestLogging();
app.UseExceptionHandler();
app.UseStatusCodePages();

if (app.Configuration.GetValue<bool>("Database:MigrateOnStartup"))
{
    using var scope = app.Services.CreateScope();
    await scope.ServiceProvider.GetRequiredService<HallyDbContext>().Database.MigrateAsync();
}

// Only on a developer's machine and in tests: a staging server is as public as production.
if (app.Environment.IsDevelopment() || app.Environment.IsEnvironment("Testing"))
{
    app.UseSwagger();
    app.UseSwaggerUI();
}

app.UseAuthentication();
app.UseDeviceRateLimitKey(); // a paired child/Kolay mod device gets its own bucket, not the shared address's
app.UseRateLimiter(); // after authentication so the assistant limit is per user
app.UseAuthorization();
app.MapControllers();
app.MapHub<Hally.Api.Features.Messages.ChatHub>(Hally.Api.Features.Messages.ChatHub.Path);
app.UseHallyJobs();
app.MapHealthChecks("/health/live", new() { Predicate = _ => false });
app.MapHealthChecks("/health/ready", new() { Predicate = c => c.Tags.Contains("ready") });

app.Run();

public partial class Program;
