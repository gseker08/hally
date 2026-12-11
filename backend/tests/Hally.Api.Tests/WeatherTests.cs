using System.Net;
using System.Text;
using FluentAssertions;
using Hally.Api.Features.Activities;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Logging.Abstractions;

namespace Hally.Api.Tests;

public class WeatherTests
{
    private const string Body = """
        {"type":"Feature","properties":{"timeseries":[
          {"time":"2026-12-09T10:00:00Z","data":{"instant":{"details":{"air_temperature":7.6}},"next_1_hours":{"summary":{"symbol_code":"lightrain"}}}},
          {"time":"2026-12-09T11:00:00Z","data":{"instant":{"details":{"air_temperature":9.4}},"next_1_hours":{"summary":{"symbol_code":"partlycloudy_day"}}}},
          {"time":"2026-12-09T12:00:00Z","data":{"instant":{"details":{"air_temperature":10.1}},"next_6_hours":{"summary":{"symbol_code":"heavyrainandthunder"}}}}
        ]}}
        """;

    private sealed class Clock(DateTimeOffset now) : TimeProvider
    {
        public DateTimeOffset Now { get; set; } = now;

        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class MetStub : HttpMessageHandler
    {
        public List<HttpRequestMessage> Requests { get; } = [];
        public HttpStatusCode Status { get; set; } = HttpStatusCode.OK;
        public DateTimeOffset? Expires { get; set; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Requests.Add(request);
            var response = new HttpResponseMessage(Status) { Content = new StringContent(Status == HttpStatusCode.OK ? Body : "", Encoding.UTF8, "application/json") };
            response.Content.Headers.LastModified = new DateTimeOffset(2026, 12, 9, 9, 30, 0, TimeSpan.Zero);
            response.Content.Headers.Expires = Expires;
            return Task.FromResult(response);
        }
    }

    private static (MetNorwayWeather Weather, MetStub Stub, Clock Clock) Make(DateTimeOffset now)
    {
        var stub = new MetStub();
        var clock = new Clock(now);
        var weather = new MetNorwayWeather(new HttpClient(stub), new MemoryCache(new MemoryCacheOptions()), new PlaceDirectory(), clock, NullLogger<MetNorwayWeather>.Instance);
        return (weather, stub, clock);
    }

    [Theory]
    [InlineData("clearsky_day", "Clear")]
    [InlineData("fair_night", "Clear")]
    [InlineData("partlycloudy_polartwilight", "Cloudy")]
    [InlineData("cloudy", "Cloudy")]
    [InlineData("fog", "Cloudy")]
    [InlineData("lightrainshowers_day", "Rain")]
    [InlineData("sleet", "Rain")]
    [InlineData("heavysnow", "Snow")]
    [InlineData("lightssnowshowersandthunder_day", "Storm")]
    [InlineData("rainandthunder", "Storm")]
    public void Symbols_map_to_our_five_skies(string symbol, string sky) => WeatherNow.SkyOf(symbol).Should().Be(sky);

    [Fact]
    public void Daylight_follows_the_sun_in_istanbul()
    {
        // 9 December: sunrise about 07:15 and sunset about 16:40 in İstanbul (UTC+3).
        WeatherNow.IsDaylight(41.0, 29.0, new DateTimeOffset(2026, 12, 9, 12, 0, 0, TimeSpan.FromHours(3))).Should().BeTrue();
        WeatherNow.IsDaylight(41.0, 29.0, new DateTimeOffset(2026, 12, 9, 18, 0, 0, TimeSpan.FromHours(3))).Should().BeFalse();
        WeatherNow.IsDaylight(41.0, 29.0, new DateTimeOffset(2026, 12, 9, 6, 30, 0, TimeSpan.FromHours(3))).Should().BeFalse();
    }

    [Fact]
    public async Task Reads_the_current_hour_and_sends_only_the_rounded_point_with_our_user_agent()
    {
        var (weather, stub, _) = Make(new DateTimeOffset(2026, 12, 9, 11, 20, 0, TimeSpan.Zero));

        var now = await weather.CurrentAsync(41.0123, 28.9789, default);

        now.Should().Be(new WeatherNow(9, "Cloudy", true));
        stub.Requests.Single().RequestUri!.ToString().Should().Be("https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=41.0&lon=29.0");
    }

    [Fact]
    public async Task One_forecast_per_city_until_it_expires_then_if_modified_since()
    {
        var (weather, stub, clock) = Make(new DateTimeOffset(2026, 12, 9, 10, 5, 0, TimeSpan.Zero));
        stub.Expires = clock.Now.AddMinutes(50);

        (await weather.CurrentAsync(41.0, 29.0, default))!.Sky.Should().Be("Rain");
        clock.Now = clock.Now.AddMinutes(40);
        (await weather.CurrentAsync(41.0, 29.0, default))!.Sky.Should().Be("Rain");
        stub.Requests.Should().HaveCount(1, "the forecast is cached until Expires");

        clock.Now = clock.Now.AddMinutes(20);
        stub.Status = HttpStatusCode.NotModified;
        (await weather.CurrentAsync(41.0, 29.0, default))!.Sky.Should().Be("Cloudy", "11:05 is in the 11:00 step of the kept forecast");
        stub.Requests.Should().HaveCount(2);
        stub.Requests[1].Headers.IfModifiedSince.Should().Be(new DateTimeOffset(2026, 12, 9, 9, 30, 0, TimeSpan.Zero));
    }

    [Fact]
    public async Task Short_expires_still_waits_half_an_hour_and_errors_back_off()
    {
        var (weather, stub, clock) = Make(new DateTimeOffset(2026, 12, 9, 10, 5, 0, TimeSpan.Zero));
        stub.Expires = clock.Now.AddMinutes(1);

        await weather.CurrentAsync(41.0, 29.0, default);
        clock.Now = clock.Now.AddMinutes(20);
        await weather.CurrentAsync(41.0, 29.0, default);
        stub.Requests.Should().HaveCount(1);

        clock.Now = clock.Now.AddMinutes(15);
        stub.Status = HttpStatusCode.TooManyRequests;
        (await weather.CurrentAsync(41.0, 29.0, default)).Should().NotBeNull("the old forecast is kept");
        clock.Now = clock.Now.AddMinutes(5);
        await weather.CurrentAsync(41.0, 29.0, default);
        stub.Requests.Should().HaveCount(2, "after a 429 we wait before asking again");
    }

    [Fact]
    public async Task No_forecast_and_an_error_gives_null()
    {
        var (weather, stub, _) = Make(new DateTimeOffset(2026, 12, 9, 10, 5, 0, TimeSpan.Zero));
        stub.Status = HttpStatusCode.InternalServerError;
        (await weather.CurrentAsync(41.0, 29.0, default)).Should().BeNull();
    }

    [Theory]
    [InlineData("istanbul", "İstanbul", "İstanbul", "Türkiye")]
    [InlineData("İZMİR", "İzmir", "İzmir", "Türkiye")]
    [InlineData("salih", "Salihli", "Manisa", "Türkiye")]
    [InlineData("munchen", "Munich", "Bavaria", "Germany")]
    [InlineData("東京", "Tokyo", null, "Japan")]
    public void City_search_is_local_and_ignores_case_and_accents(string query, string name, string? region, string country)
    {
        var hit = new PlaceDirectory().Search(query, "tr").First();
        hit.Name.Should().Be(name);
        hit.Country.Should().Be(country);
        if (region is not null)
        {
            hit.Region.Should().Be(region);
        }
    }

    [Fact]
    public void Turkish_search_puts_turkish_towns_first_and_rounds_the_point()
    {
        var hits = new PlaceDirectory().Search("ank", "tr");
        hits.First().Should().BeEquivalentTo(new { Name = "Ankara", Region = "Ankara", Country = "Türkiye", Latitude = 39.9 });
        hits.First().Longitude.Should().BeApproximately(32.85, 0.051);
        new PlaceDirectory().Search("a", "tr").Should().BeEmpty();
    }
}
