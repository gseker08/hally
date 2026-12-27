using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using FluentAssertions;
using Microsoft.AspNetCore.Hosting;

namespace Hally.Api.Tests;

/// <summary>Flood protection (Common/RateLimits.cs): per address for anonymous calls, per person once signed in,
/// and a tighter limit on sign-in and token refresh. The shared factory turns the limits off, so this test runs its own host.</summary>
[Collection(ApiCollection.Name)]
public class RateLimitTests(HallyApiFactory api)
{
    [Fact]
    public async Task Floods_get_429_with_retry_after_but_health_and_other_people_keep_working()
    {
        using var limited = api.WithWebHostBuilder(b =>
        {
            b.UseSetting("RateLimit:Enabled", "true");
            b.UseSetting("RateLimit:AddressPerMinute", "6");
            b.UseSetting("RateLimit:UserPerMinute", "12");
            b.UseSetting("RateLimit:AuthPerMinute", "4");
        });

        var anon = limited.CreateClient();
        for (var i = 0; i < 6; i++)
        {
            (await anon.GetAsync("/api/v1/privacy")).StatusCode.Should().Be(HttpStatusCode.OK);
        }

        var blocked = await anon.GetAsync("/api/v1/privacy");
        blocked.StatusCode.Should().Be(HttpStatusCode.TooManyRequests);
        blocked.Headers.RetryAfter.Should().NotBeNull();
        (await anon.GetAsync("/health/live")).StatusCode.Should().Be(HttpStatusCode.OK);

        // Sign-in has its own bucket (4), which also counts against the address bucket; use a fresh host.
        using var auth = api.WithWebHostBuilder(b =>
        {
            b.UseSetting("RateLimit:Enabled", "true");
            b.UseSetting("RateLimit:AddressPerMinute", "100");
            b.UseSetting("RateLimit:AuthPerMinute", "4");
        });
        var guesser = auth.CreateClient();
        for (var i = 0; i < 4; i++)
        {
            (await guesser.PostAsJsonAsync("/api/v1/auth/refresh", new { refreshToken = $"wrong-{i}" })).StatusCode.Should().Be(HttpStatusCode.Unauthorized);
        }

        (await guesser.PostAsJsonAsync("/api/v1/auth/refresh", new { refreshToken = "wrong-5" })).StatusCode.Should().Be(HttpStatusCode.TooManyRequests);

        // A signed-in person counts against their own bucket, not the (here exhausted) address bucket.
        using var people = api.WithWebHostBuilder(b =>
        {
            b.UseSetting("RateLimit:Enabled", "true");
            b.UseSetting("RateLimit:AddressPerMinute", "3");
            b.UseSetting("RateLimit:UserPerMinute", "5");
            b.UseSetting("RateLimit:AuthPerMinute", "100");
        });
        var token = await SignInAsync(people, "ratelimit-a@test.local");
        var other = await SignInAsync(people, "ratelimit-b@test.local");
        var stranger = people.CreateClient();
        (await stranger.GetAsync("/api/v1/privacy")).StatusCode.Should().Be(HttpStatusCode.OK); // 3rd anonymous call
        (await stranger.GetAsync("/api/v1/privacy")).StatusCode.Should().Be(HttpStatusCode.TooManyRequests);

        var a = Authed(people, token);
        for (var i = 0; i < 5; i++)
        {
            (await a.GetAsync("/api/v1/me")).StatusCode.Should().Be(HttpStatusCode.OK);
        }

        (await a.GetAsync("/api/v1/me")).StatusCode.Should().Be(HttpStatusCode.TooManyRequests);
        (await Authed(people, other).GetAsync("/api/v1/me")).StatusCode.Should().Be(HttpStatusCode.OK);
    }

    [Fact]
    public async Task Each_paired_child_or_easy_mode_device_has_its_own_bucket_not_the_shared_address()
    {
        // Pair two devices on the unlimited host; their tokens live in the same database.
        var owner = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Elif");
        var family = (await (await owner.PostIdempotentAsync("/api/v1/families", new { name = "Ev", timeZoneId = "Etc/GMT" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        async Task<string> PairAsync(string name)
        {
            var child = (await (await owner.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = name }))
                .Content.ReadFromJsonAsync<ChildBody>())!;
            var code = (await (await owner.PostAsync($"/api/v1/families/{family.Id}/children/{child.Id}/pairing-code", null))
                .Content.ReadFromJsonAsync<PairingCodeBody>())!;
            return (await (await api.CreateClient().PostAsJsonAsync("/api/v1/child/pair", new { code = code.Code }))
                .Content.ReadFromJsonAsync<PairResultBody>())!.Token;
        }

        var deniz = await PairAsync("Deniz");
        var ela = await PairAsync("Ela");

        // Home Wi-Fi: every client below shares one address, and the address bucket is already used up.
        using var home = api.WithWebHostBuilder(b =>
        {
            b.UseSetting("RateLimit:Enabled", "true");
            b.UseSetting("RateLimit:AddressPerMinute", "2");
            b.UseSetting("RateLimit:UserPerMinute", "4");
            b.UseSetting("RateLimit:AuthPerMinute", "100");
        });
        HttpClient Device(string token)
        {
            var client = home.CreateClient();
            client.DefaultRequestHeaders.Add("X-Hally-Child", token);
            return client;
        }

        var stranger = home.CreateClient();
        for (var i = 0; i < 2; i++)
        {
            (await stranger.GetAsync("/api/v1/privacy")).StatusCode.Should().Be(HttpStatusCode.OK);
        }

        (await stranger.GetAsync("/api/v1/privacy")).StatusCode.Should().Be(HttpStatusCode.TooManyRequests);

        var denizTablet = Device(deniz);
        for (var i = 0; i < 4; i++)
        {
            (await denizTablet.GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.OK);
        }

        (await denizTablet.GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.TooManyRequests);
        (await Device(ela).GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.OK);

        // A made-up token does not get a bucket of its own: it counts against the (used up) address.
        (await Device($"made-up-{Guid.NewGuid():N}").GetAsync("/api/v1/child/home")).StatusCode.Should().Be(HttpStatusCode.TooManyRequests);
    }

    private static async Task<string> SignInAsync(Microsoft.AspNetCore.Mvc.Testing.WebApplicationFactory<Program> host, string email)
    {
        var res = await host.CreateClient().PostAsJsonAsync("/api/v1/auth/dev", new { idToken = $"dev:{email}:Test", locale = "tr" });
        res.EnsureSuccessStatusCode();
        return (await res.Content.ReadFromJsonAsync<AuthBody>())!.Tokens.AccessToken;
    }

    private static HttpClient Authed(Microsoft.AspNetCore.Mvc.Testing.WebApplicationFactory<Program> host, string token)
    {
        var client = host.CreateClient();
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
        return client;
    }
}
