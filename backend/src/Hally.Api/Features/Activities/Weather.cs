using System.Globalization;
using System.IO.Compression;
using System.Net;
using System.Text;
using System.Text.Json.Serialization;
using Microsoft.Extensions.Caching.Memory;

namespace Hally.Api.Features.Activities;

/// <param name="Sky">Clear, Cloudy, Rain, Snow or Storm.</param>
public record WeatherNow(int TemperatureC, string Sky, bool IsDay)
{
    /// <summary>Good enough to send a child outside: dry, daylight and not too cold or hot.</summary>
    public bool GoodForOutside => IsDay && Sky is "Clear" or "Cloudy" && TemperatureC is >= 5 and <= 33;

    /// <summary>MET Norway's symbol codes ("partlycloudy_day", "lightrainshowersandthunder", ...) as our five skies.</summary>
    public static string SkyOf(string symbol)
    {
        var s = symbol.Split('_')[0];
        if (s.Contains("thunder", StringComparison.Ordinal))
        {
            return "Storm";
        }

        if (s.Contains("snow", StringComparison.Ordinal))
        {
            return "Snow";
        }

        return s switch
        {
            "clearsky" or "fair" => "Clear",
            "partlycloudy" or "cloudy" or "fog" => "Cloudy",
            _ => "Rain",
        };
    }

    /// <summary>The sun is above the horizon (refraction included). A standard NOAA-style approximation, a minute or
    /// two out at most, which is plenty for "is it dark outside".</summary>
    public static bool IsDaylight(double latitude, double longitude, DateTimeOffset at)
    {
        var utc = at.UtcDateTime;
        var gamma = 2 * Math.PI / 365 * (utc.DayOfYear - 1 + (utc.Hour - 12) / 24.0);
        var eqTime = 229.18 * (0.000075 + 0.001868 * Math.Cos(gamma) - 0.032077 * Math.Sin(gamma)
                               - 0.014615 * Math.Cos(2 * gamma) - 0.040849 * Math.Sin(2 * gamma));
        var decl = 0.006918 - 0.399912 * Math.Cos(gamma) + 0.070257 * Math.Sin(gamma) - 0.006758 * Math.Cos(2 * gamma)
                   + 0.000907 * Math.Sin(2 * gamma) - 0.002697 * Math.Cos(3 * gamma) + 0.00148 * Math.Sin(3 * gamma);
        var solarMinutes = utc.Hour * 60 + utc.Minute + utc.Second / 60.0 + eqTime + 4 * longitude;
        var hourAngle = (solarMinutes / 4 - 180) * Math.PI / 180;
        var lat = latitude * Math.PI / 180;
        var sinElevation = Math.Sin(lat) * Math.Sin(decl) + Math.Cos(lat) * Math.Cos(decl) * Math.Cos(hourAngle);
        return Math.Asin(Math.Clamp(sinElevation, -1, 1)) * 180 / Math.PI > -0.833;
    }
}

public record WeatherPlaceDto(string Name, string? Region, string? Country, double Latitude, double Longitude);

/// <summary>Current weather for a city, and the city search for the family setting. Failures return null/empty: the
/// ideas then simply mix indoors and outdoors.</summary>
public interface IWeatherService
{
    Task<WeatherNow?> CurrentAsync(double latitude, double longitude, CancellationToken ct);

    Task<IReadOnlyList<WeatherPlaceDto>> SearchAsync(string query, string language, CancellationToken ct);
}

public class WeatherOptions
{
    public const string Section = "Weather";

    /// <summary>MET Norway wants the app and a way to reach us (site or e-mail); generic agents are refused.</summary>
    public string UserAgent { get; set; } = "Hally/1.0 (+https://hally.lusnikaapps.com)";
}

/// <summary>
/// MET Norway Locationforecast (api.met.no, free incl. commercial use, data CC BY 4.0 - credited in the app). Only the
/// city's point rounded to 0.1° leaves the server, never the user's address or IP. One forecast per city is cached until
/// its <c>Expires</c> (at least 30 minutes), refreshed with <c>If-Modified-Since</c>, and "now" is read from its hourly
/// steps. The city search is local (<see cref="PlaceDirectory"/>), so search words never leave the server.
/// </summary>
public sealed class MetNorwayWeather(HttpClient http, IMemoryCache cache, PlaceDirectory places, TimeProvider clock, ILogger<MetNorwayWeather> logger)
    : IWeatherService
{
    private static readonly TimeSpan MinCache = TimeSpan.FromMinutes(30);
    private static readonly TimeSpan KeepForRefresh = TimeSpan.FromHours(12);
    private static readonly TimeSpan BackOff = TimeSpan.FromMinutes(15);

    public async Task<WeatherNow?> CurrentAsync(double latitude, double longitude, CancellationToken ct)
    {
        latitude = Math.Round(latitude, 1);
        longitude = Math.Round(longitude, 1);
        var key = string.Create(CultureInfo.InvariantCulture, $"metno:{latitude:F1}:{longitude:F1}");
        var now = clock.GetUtcNow();
        cache.TryGetValue(key, out Forecast? held);
        if (held is null || held.FreshUntil <= now)
        {
            held = await FetchAsync(key, latitude, longitude, held, now, ct);
        }

        return held?.At(latitude, longitude, now);
    }

    public Task<IReadOnlyList<WeatherPlaceDto>> SearchAsync(string query, string language, CancellationToken ct) =>
        Task.FromResult(places.Search(query, language));

    private async Task<Forecast?> FetchAsync(string key, double latitude, double longitude, Forecast? held, DateTimeOffset now, CancellationToken ct)
    {
        try
        {
            var url = string.Create(CultureInfo.InvariantCulture,
                $"https://api.met.no/weatherapi/locationforecast/2.0/compact?lat={latitude:F1}&lon={longitude:F1}");
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            if (held?.LastModified is { } since)
            {
                request.Headers.IfModifiedSince = since;
            }

            using var response = await http.SendAsync(request, ct);
            if (response.StatusCode == HttpStatusCode.NotModified && held is not null)
            {
                return Keep(key, held with { FreshUntil = FreshUntil(response, now) });
            }

            if (response.StatusCode == (HttpStatusCode)203)
            {
                logger.LogWarning("MET Norway says Locationforecast 2.0 is deprecated; move to the new version");
            }

            if (!response.IsSuccessStatusCode)
            {
                // 429 or an outage: don't hammer them; keep the old forecast a little longer if there is one.
                logger.LogWarning("Weather lookup failed with {Status}", (int)response.StatusCode);
                return held is null ? null : Keep(key, held with { FreshUntil = now + BackOff });
            }

            var body = await response.Content.ReadFromJsonAsync<ForecastBody>(ct);
            var steps = body?.Properties?.Timeseries?
                .Where(t => t.Data?.Instant?.Details?.AirTemperature is not null)
                .Select(t => new Step(t.Time, t.Data!.Instant!.Details!.AirTemperature!.Value,
                    t.Data.Next1Hours?.Summary?.SymbolCode ?? t.Data.Next6Hours?.Summary?.SymbolCode))
                .ToList();
            if (steps is not { Count: > 0 })
            {
                return held;
            }

            return Keep(key, new Forecast(steps, FreshUntil(response, now), response.Content.Headers.LastModified));
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
        {
            logger.LogWarning(e, "Weather lookup failed");
            return held is null ? null : Keep(key, held with { FreshUntil = now + BackOff });
        }
    }

    private Forecast Keep(string key, Forecast forecast)
    {
        cache.Set(key, forecast, KeepForRefresh);
        return forecast;
    }

    private static DateTimeOffset FreshUntil(HttpResponseMessage response, DateTimeOffset now) =>
        response.Content.Headers.Expires is { } expires && expires > now + MinCache ? expires : now + MinCache;

    private sealed record Step(DateTimeOffset Time, double Temperature, string? Symbol);

    private sealed record Forecast(List<Step> Steps, DateTimeOffset FreshUntil, DateTimeOffset? LastModified)
    {
        /// <summary>The hourly step we are in (the last one that has started), with a symbol.</summary>
        public WeatherNow? At(double latitude, double longitude, DateTimeOffset now)
        {
            var step = Steps.LastOrDefault(s => s.Time <= now && s.Symbol is not null) ?? Steps.FirstOrDefault(s => s.Symbol is not null);
            if (step is null || now - step.Time > TimeSpan.FromHours(6))
            {
                return null;
            }

            return new WeatherNow((int)Math.Round(step.Temperature), WeatherNow.SkyOf(step.Symbol!), WeatherNow.IsDaylight(latitude, longitude, now));
        }
    }

    private sealed record ForecastBody([property: JsonPropertyName("properties")] PropertiesBody? Properties);

    private sealed record PropertiesBody([property: JsonPropertyName("timeseries")] List<TimeStepBody>? Timeseries);

    private sealed record TimeStepBody([property: JsonPropertyName("time")] DateTimeOffset Time, [property: JsonPropertyName("data")] StepDataBody? Data);

    private sealed record StepDataBody(
        [property: JsonPropertyName("instant")] InstantBody? Instant,
        [property: JsonPropertyName("next_1_hours")] PeriodBody? Next1Hours,
        [property: JsonPropertyName("next_6_hours")] PeriodBody? Next6Hours);

    private sealed record InstantBody([property: JsonPropertyName("details")] DetailsBody? Details);

    private sealed record DetailsBody([property: JsonPropertyName("air_temperature")] double? AirTemperature);

    private sealed record PeriodBody([property: JsonPropertyName("summary")] SummaryBody? Summary);

    private sealed record SummaryBody([property: JsonPropertyName("symbol_code")] string? SymbolCode);
}

/// <summary>
/// The city search, from an embedded list of GeoNames towns (CC BY 4.0, credited in the app): every country's towns of
/// 15 000+ people and Türkiye's of 5 000+. Built by <c>backend/tools/build_places.py</c>. Loaded on first use; matches
/// the start of the name or of any alternate name (other languages and scripts), ignoring case and accents.
/// </summary>
public sealed class PlaceDirectory
{
    private readonly Lazy<(Place[] Places, Dictionary<string, string> Countries)> data = new(Load);

    public IReadOnlyList<WeatherPlaceDto> Search(string query, string language, int max = 6)
    {
        var q = Fold(query.Trim());
        if (q.Length < 2)
        {
            return [];
        }

        var (places, countries) = data.Value;
        var home = language == "tr" ? "TR" : null;
        return places
            .Select(p => (Place: p, Rank: p.Name == q ? 0 : p.Name.StartsWith(q, StringComparison.Ordinal) ? 1 : p.Alternates.Contains("|" + q, StringComparison.Ordinal) ? 2 : -1))
            .Where(x => x.Rank >= 0)
            .OrderBy(x => x.Rank)
            .ThenBy(x => x.Place.Country == home ? 0 : 1)
            .ThenByDescending(x => x.Place.Population)
            .Take(max)
            .Select(x => new WeatherPlaceDto(x.Place.Display, x.Place.Region, countries.GetValueOrDefault(x.Place.Country, x.Place.Country),
                Math.Round(x.Place.Latitude, 1), Math.Round(x.Place.Longitude, 1)))
            .ToList();
    }

    /// <summary>Lowercase, no accents; Turkish dotted/dotless i both become i.</summary>
    public static string Fold(string s)
    {
        var d = s.Replace('İ', 'i').Replace('ı', 'i').ToLowerInvariant().Normalize(NormalizationForm.FormD);
        var b = new StringBuilder(d.Length);
        foreach (var c in d)
        {
            if (CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark)
            {
                b.Append(c);
            }
        }

        return b.ToString();
    }

    private static (Place[], Dictionary<string, string>) Load()
    {
        using var stream = typeof(PlaceDirectory).Assembly.GetManifestResourceStream("Hally.Api.places.tsv.gz")
            ?? throw new InvalidOperationException("places.tsv.gz is not embedded");
        using var reader = new StreamReader(new GZipStream(stream, CompressionMode.Decompress), Encoding.UTF8);
        var places = new List<Place>(36_000);
        var countries = new Dictionary<string, string>();
        while (reader.ReadLine() is { } line)
        {
            var f = line.Split('\t');
            if (f[0] == "#C")
            {
                countries[f[1]] = f[2];
                continue;
            }

            var alternates = f[6].Length == 0 ? "" : "|" + string.Join('|', f[6].Split('|').Select(Fold));
            places.Add(new Place(f[0], Fold(f[0]), f[1].Length == 0 ? null : f[1], f[2],
                double.Parse(f[3], CultureInfo.InvariantCulture), double.Parse(f[4], CultureInfo.InvariantCulture),
                long.Parse(f[5], CultureInfo.InvariantCulture), alternates));
        }

        return (places.ToArray(), countries);
    }

    private sealed record Place(string Display, string Name, string? Region, string Country, double Latitude, double Longitude, long Population, string Alternates);
}
