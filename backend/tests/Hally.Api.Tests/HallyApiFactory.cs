using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Infrastructure.Ai;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Testcontainers.PostgreSql;

namespace Hally.Api.Tests;

/// <summary>
/// Boots the real API against a real PostgreSQL. Uses Testcontainers by default; set
/// HALLY_TEST_CONNECTION (a server connection string) to reuse an existing server instead.
/// </summary>
public sealed class HallyApiFactory : WebApplicationFactory<Program>, IAsyncLifetime
{
    private PostgreSqlContainer? _container;
    private string _connectionString = default!;

    public const string AdminKey = "test-admin-key-0123456789abcdef";
    public const string LiveKitKey = "testkey";
    public const string LiveKitSecret = "test-livekit-secret-0123456789-abcdefgh";

    public TestClock Clock { get; } = new();
    public FakeVisionModel Ai { get; } = new();
    public RecordingPushSender Push { get; } = new();
    public RecordingVoipPushSender Voip { get; } = new();
    public FakeChatModel Chat { get; } = new();
    public FakeTranscriber Transcriber { get; } = new();
    public FakeWeather Weather { get; } = new();
    public string StorageRoot { get; } = Path.Combine(Path.GetTempPath(), $"hally-docs-{Guid.NewGuid():N}");

    public async Task InitializeAsync()
    {
        var external = Environment.GetEnvironmentVariable("HALLY_TEST_CONNECTION");
        if (!string.IsNullOrWhiteSpace(external))
        {
            _connectionString = $"{external.TrimEnd(';')};Database=hally_test_{Guid.NewGuid():N}";
        }
        else
        {
            _container = new PostgreSqlBuilder("postgres:16-alpine").Build();
            await _container.StartAsync();
            _connectionString = _container.GetConnectionString();
        }

        using var scope = Services.CreateScope();
        await scope.ServiceProvider.GetRequiredService<HallyDbContext>().Database.MigrateAsync();
    }

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseEnvironment("Testing");
        builder.UseSetting("ConnectionStrings:Hally", _connectionString);
        builder.UseSetting("Jwt:SigningKey", "test-signing-key-0123456789-abcdefghijkl");
        builder.UseSetting("ExternalAuth:EnableDevProvider", "true");
        builder.UseSetting("App:PublicBaseUrl", "https://hally.test");
        builder.UseSetting("Storage:Root", StorageRoot);
        builder.UseSetting("Demo:ScansPerHour", "5");
        builder.UseSetting("Jobs:Enabled", "false");
        builder.UseSetting("Billing:SandboxPurchases", "true");
        builder.UseSetting("Billing:Google:NotificationToken", "test-rtdn");
        builder.UseSetting("Admin:ApiKey", HallyApiFactory.AdminKey);
        builder.UseSetting("Calls:LiveKitUrl", "wss://rtc.hally.test");
        builder.UseSetting("Calls:ApiKey", HallyApiFactory.LiveKitKey);
        builder.UseSetting("Calls:ApiSecret", HallyApiFactory.LiveKitSecret);
        // Every test pairs child phones from the same address; the limit itself is not what they test.
        builder.UseSetting("ChildMode:PairAttemptsPer10Minutes", "1000");
        // Tests send hundreds of requests a second as one person; RateLimitTests turns the limits back on.
        builder.UseSetting("RateLimit:Enabled", "false");
        builder.UseSetting("Storage:EncryptionKey", Convert.ToBase64String(new byte[32].Select((_, i) => (byte)i).ToArray()));
        builder.ConfigureServices(s =>
        {
            s.RemoveAll<TimeProvider>();
            s.AddSingleton<TimeProvider>(Clock);
            // Tests move the clock by hours and days; access token lifetimes are not what they test.
            s.PostConfigure<JwtBearerOptions>(JwtBearerDefaults.AuthenticationScheme, o =>
                o.TokenValidationParameters.LifetimeValidator = (_, _, _, _) => true);
            s.RemoveAll<IVisionModel>();
            s.AddSingleton<IVisionModel>(Ai);
            s.RemoveAll<IPushSender>();
            s.AddSingleton<IPushSender>(Push);
            s.RemoveAll<IVoipPushSender>();
            s.AddSingleton<IVoipPushSender>(Voip);
            s.RemoveAll<IChatModel>();
            s.AddSingleton<IChatModel>(Chat);
            s.RemoveAll<ITranscriber>();
            s.AddSingleton<ITranscriber>(Transcriber);
            s.RemoveAll<Hally.Api.Features.Activities.IWeatherService>();
            s.AddSingleton<Hally.Api.Features.Activities.IWeatherService>(Weather);
        });
    }

    public new async Task DisposeAsync()
    {
        if (_container is null)
        {
            using var scope = Services.CreateScope();
            await scope.ServiceProvider.GetRequiredService<HallyDbContext>().Database.EnsureDeletedAsync();
        }

        await base.DisposeAsync();
        if (_container is not null)
        {
            await _container.DisposeAsync();
        }
    }

    /// <summary>Signs a user in through the dev provider and returns an authenticated client.</summary>
    /// <param name="aiConsent">Agrees to the AI service like the app's consent sheet does (false to test the guard).</param>
    public async Task<HttpClient> SignInAsync(string email, string name, string locale = "tr", bool aiConsent = true)
    {
        var client = CreateClient();
        var res = await client.PostAsJsonAsync("/api/v1/auth/dev", new { idToken = $"dev:{email}:{name}", locale });
        res.EnsureSuccessStatusCode();
        var body = await res.Content.ReadFromJsonAsync<AuthBody>();
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", body!.Tokens.AccessToken);
        if (aiConsent)
        {
            (await client.PutAsJsonAsync("/api/v1/me/consents/ai", new { granted = true })).EnsureSuccessStatusCode();
        }

        return client;
    }
}

public record TokensBody(string AccessToken, string RefreshToken);
public record AuthBody(Guid UserId, bool IsNewUser, TokensBody Tokens);

[CollectionDefinition(Name)]
public class ApiCollection : ICollectionFixture<HallyApiFactory>
{
    public const string Name = "api";
}

public static class HttpExtensions
{
    /// <summary>The parent's "Onaylıyorum" on the health consent sheet (needed before the first health record).</summary>
    public static async Task GiveHealthConsentAsync(this HttpClient parent, Guid familyId, Guid childId) =>
        (await parent.PostAsJsonAsync($"/api/v1/families/{familyId}/children/{childId}/health-consent", new { mode = "parent" })).EnsureSuccessStatusCode();

    public static async Task GiveHealthConsentAsync(this HttpClient parent, string familyPath, Guid childId) =>
        (await parent.PostAsJsonAsync($"{familyPath}/children/{childId}/health-consent", new { mode = "parent" })).EnsureSuccessStatusCode();

    /// <summary>Makes the family Hally Plus with a sandbox yearly purchase by this parent (features the free plan
    /// limits: weekly report, calendar sync, strict device control...).</summary>
    public static async Task MakePlusAsync(this HttpClient parent, Guid familyId)
    {
        var token = $"sandbox:hally_plus_yearly:{Guid.NewGuid():N}";
        (await parent.PostIdempotentAsync($"/api/v1/families/{familyId}/subscription/purchases",
            new { store = "GooglePlay", productId = "hally_plus_yearly", token })).EnsureSuccessStatusCode();
    }

    public static Task<HttpResponseMessage> PostIdempotentAsync(this HttpClient client, string url, object? body, string? key = null)
    {
        var request = new HttpRequestMessage(HttpMethod.Post, url) { Content = JsonContent.Create(body ?? new { }) };
        request.Headers.Add("Idempotency-Key", key ?? Guid.NewGuid().ToString());
        return client.SendAsync(request);
    }
}

/// <summary>System time plus an adjustable offset. Starts at noon of today in Istanbul (the default family time zone),
/// so tests that add or backdate minutes never cross the family's midnight, whenever CI runs. Token lifetimes are not
/// checked in tests (see ConfigureWebHost), so moving the clock never signs anyone out.</summary>
public sealed class TestClock : TimeProvider
{
    public TimeSpan Offset { get; private set; } = ToFamilyNoon(TimeProvider.System.GetUtcNow());

    /// <summary>Moves to the next noon in the family's zone, never back: rows stamped with the real time (such as
    /// <c>Entity.CreatedAt</c>) must not end up later than the test clock, or "joined after this message" and
    /// "overdue" checks flip depending on the hour the suite runs.</summary>
    private static TimeSpan ToFamilyNoon(DateTimeOffset now)
    {
        var offset = TimeSpan.FromHours(12) - FamilyTimeZone.ToFamilyTime(now, FamilyTimeZone.Default).TimeOfDay;
        return offset < TimeSpan.Zero ? offset + TimeSpan.FromDays(1) : offset;
    }

    public override DateTimeOffset GetUtcNow() => base.GetUtcNow() + Offset;

    public void Advance(TimeSpan by) => Offset += by;
}

/// <summary>Scriptable stand-in for the LLM. Tests set <see cref="Respond"/> to return canned JSON.</summary>
public sealed class FakeVisionModel : IVisionModel
{
    public Func<StructuredRequest, string> Respond { get; set; } = _ => """{"summary":null,"items":[]}""";
    public bool Unavailable { get; set; }
    public List<StructuredRequest> Requests { get; } = [];

    public Task<JsonDocument> CompleteJsonAsync(StructuredRequest request, CancellationToken ct)
    {
        Requests.Add(request);
        if (Unavailable)
        {
            throw new AiUnavailableException("fake outage");
        }

        return Task.FromResult(JsonDocument.Parse(Respond(request)));
    }
}

/// <summary>Captures pushes; tokens starting with "dead" are reported invalid, like FCM UNREGISTERED.</summary>
public sealed class RecordingPushSender : IPushSender
{
    public List<(string Token, PushMessage Message)> Sent { get; } = [];

    public Task<IReadOnlyList<string>> SendAsync(IReadOnlyList<string> tokens, PushMessage message, CancellationToken ct)
    {
        lock (Sent)
        {
            Sent.AddRange(tokens.Select(t => (t, message)));
        }

        return Task.FromResult<IReadOnlyList<string>>(tokens.Where(t => t.StartsWith("dead", StringComparison.Ordinal)).ToList());
    }
}

/// <summary>Captures iPhone VoIP pushes; tokens starting with "dead" are reported invalid, like APNs 410, and tokens
/// starting with "fail" are not delivered (e.g. a wrong key, 403).</summary>
public sealed class RecordingVoipPushSender : IVoipPushSender
{
    public List<(string Token, VoipCall Call)> Sent { get; } = [];

    public bool Configured => true;

    public Task<VoipSendResult> SendAsync(IReadOnlyList<string> tokens, VoipCall call, CancellationToken ct)
    {
        lock (Sent)
        {
            Sent.AddRange(tokens.Select(t => (t, call)));
        }

        var dead = tokens.Where(t => t.StartsWith("dead", StringComparison.Ordinal)).ToList();
        return Task.FromResult(new VoipSendResult(dead, dead.Concat(tokens.Where(t => t.StartsWith("fail", StringComparison.Ordinal))).ToList()));
    }
}

/// <summary>Scriptable chat model. <see cref="Respond"/> sees the full message list (including tool results) for each round.</summary>
public sealed class FakeChatModel : IChatModel
{
    public Func<IReadOnlyList<ChatTurn>, ChatCompletion> Respond { get; set; } = _ => throw new AiUnavailableException("not configured in this test");
    public List<IReadOnlyList<ChatTurn>> Calls { get; } = [];

    public Task<ChatCompletion> CompleteAsync(IReadOnlyList<ChatTurn> messages, IReadOnlyList<ChatTool> tools, CancellationToken ct)
    {
        lock (Calls)
        {
            Calls.Add(messages.ToList());
        }

        return Task.FromResult(Respond(messages));
    }
}

public sealed class FakeWeather : Hally.Api.Features.Activities.IWeatherService
{
    public Hally.Api.Features.Activities.WeatherNow? Now { get; set; }

    public Task<Hally.Api.Features.Activities.WeatherNow?> CurrentAsync(double latitude, double longitude, CancellationToken ct) => Task.FromResult(Now);

    public Task<IReadOnlyList<Hally.Api.Features.Activities.WeatherPlaceDto>> SearchAsync(string query, string language, CancellationToken ct) =>
        Task.FromResult<IReadOnlyList<Hally.Api.Features.Activities.WeatherPlaceDto>>(
            query.StartsWith("Ank", StringComparison.OrdinalIgnoreCase) ? [new("Ankara", "Ankara", "Türkiye", 39.9, 32.9)] : []);
}

/// <summary>Stand-in speech-to-text: returns <see cref="Text"/> and records the calls.</summary>
public sealed class FakeTranscriber : ITranscriber
{
    public string Text { get; set; } = "Servis 10 dakika gecikecek, kapıda bekle.";
    public bool Unavailable { get; set; }
    public List<(int Bytes, string ContentType, string? Language)> Calls { get; } = [];

    public Task<string> TranscribeAsync(byte[] audio, string contentType, string? language, CancellationToken ct)
    {
        lock (Calls)
        {
            Calls.Add((audio.Length, contentType, language));
        }

        return Unavailable ? throw new AiUnavailableException("fake outage") : Task.FromResult(Text);
    }
}
