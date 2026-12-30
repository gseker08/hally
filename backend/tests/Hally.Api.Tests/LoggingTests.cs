using System.Net;
using FluentAssertions;
using Hally.Api.Common;
using Sentry;
using Serilog.Events;
using Serilog.Parsing;

namespace Hally.Api.Tests;

public class LogScrubberTests
{
    [Theory]
    [InlineData("/ics/AbC123xyz.ics", "/ics/[token]")]
    [InlineData("/s/AbCdEf123/tasks/42/done", "/s/[token]/tasks/42/done")]
    [InlineData("/i/tok_123", "/i/[token]")]
    [InlineData("/api/v1/invitations/tok123/accept", "/api/v1/invitations/[token]/accept")]
    [InlineData("/api/v1/families/1/invitations", "/api/v1/families/1/invitations")]
    [InlineData("/api/v1/families/3f2a9c1e-5b7d-4e8a-9c21-7d4e5f6a8b90/tasks", "/api/v1/families/3f2a9c1e-5b7d-4e8a-9c21-7d4e5f6a8b90/tasks")]
    [InlineData("/hubs/chat", "/hubs/chat")]
    public void Paths_lose_link_tokens_only(string path, string expected) =>
        LogScrubber.Mask(path).Should().Be(expected);

    [Theory]
    [InlineData("Rejected token for ayse.yilmaz@example.com", "Rejected token for [email]")]
    [InlineData("call +90 532 123 45 67 now", "call [phone] now")]
    [InlineData("call 05321234567 now", "call [phone] now")]
    [InlineData("Reminders: 12 sent, 3 cancelled", "Reminders: 12 sent, 3 cancelled")]
    [InlineData("01234567-89ab-cdef-0123-456789abcdef", "01234567-89ab-cdef-0123-456789abcdef")]
    [InlineData("2026-12-03T09:51:52Z", "2026-12-03T09:51:52Z")]
    public void Emails_and_phone_numbers_are_masked(string text, string expected) =>
        LogScrubber.Mask(text).Should().Be(expected);

    [Fact]
    public void Every_string_property_is_scrubbed_before_a_sink_sees_it()
    {
        var e = new LogEvent(DateTimeOffset.UtcNow, LogEventLevel.Information, null,
            new MessageTemplateParser().Parse("HTTP {RequestPath} by {Reason} {Count}"),
            [
                new LogEventProperty("RequestPath", new ScalarValue("/ics/secret.ics")),
                new LogEventProperty("Reason", new ScalarValue("a@b.co rejected")),
                new LogEventProperty("Count", new ScalarValue(3)),
            ]);

        new ScrubbingEnricher().Enrich(e, null!);

        e.RenderMessage().Should().Be("HTTP \"/ics/[token]\" by \"[email] rejected\" 3");
    }

    [Theory]
    [InlineData("abc12345-def", "abc12345-def")]
    [InlineData("short", null)]
    [InlineData("has space in it", null)]
    [InlineData("line\nbreak-injection", null)]
    [InlineData(null, null)]
    public void Correlation_ids_from_callers_must_be_plain(string? header, string? expected) =>
        Logging.CorrelationIdFrom(header).Should().Be(expected);

    [Fact]
    public void Error_reports_mask_calendar_feeds_and_query_strings()
    {
        var e = new SentryEvent { Message = new SentryMessage { Formatted = "Failed for x@y.com" } };
        e.Request.Url = "https://api.hally.app/ics/AbC123.ics?x=1";
        var scrubbed = ErrorMonitoring.Scrub(e, new SentryHint());
        scrubbed.Request.Url.Should().Be("https://api.hally.app/ics/[token]");
        scrubbed.Message!.Formatted.Should().Be("Failed for [email]");
    }

    [Fact]
    public void Error_reports_carry_only_the_code_error_not_who_had_it()
    {
        var family = Guid.NewGuid();
        var e = new SentryEvent(new InvalidOperationException($"Family {family} has no owner"))
        {
            Message = new SentryMessage { Message = "Push failed for {Name} in family {FamilyId}", Formatted = $"Push failed for \"Ayşe\" in family {family}" },
            User = new SentryUser { Id = "u1", Email = "a@b.com", IpAddress = "1.2.3.4" },
            ServerName = "ns1",
            SentryExceptions = [new Sentry.Protocol.SentryException { Type = "System.InvalidOperationException", Value = $"Family {family} has no owner" }],
        };
        e.SetExtra("UserId", Guid.NewGuid().ToString());
        e.SetExtra("Name", "Ayşe");
        e.SetTag("FamilyId", family.ToString());
        e.SetTag("correlation_id", "abc12345");

        var s = ErrorMonitoring.Scrub(e, new SentryHint());

        s.Message!.Formatted.Should().Be("Push failed for {Name} in family {FamilyId}");
        s.SentryExceptions!.Single().Value.Should().Be("Family [id] has no owner");
        s.SentryExceptions!.Single().Type.Should().Be("System.InvalidOperationException");
        s.User.Id.Should().BeNull();
        s.User.Email.Should().BeNull();
        s.User.IpAddress.Should().BeNull();
        s.ServerName.Should().BeNull();
        s.Extra.Should().BeEmpty();
        s.Tags.Keys.Should().BeEquivalentTo(["correlation_id"]);
    }
}

[Collection(ApiCollection.Name)]
public class CorrelationIdTests(HallyApiFactory api)
{
    [Fact]
    public async Task Every_response_carries_a_correlation_id_and_echoes_a_valid_one()
    {
        var client = api.CreateClient();
        var plain = await client.GetAsync("/health/live");
        plain.StatusCode.Should().Be(HttpStatusCode.OK);
        plain.Headers.GetValues(Logging.CorrelationHeader).Single().Should().NotBeNullOrWhiteSpace();

        var request = new HttpRequestMessage(HttpMethod.Get, "/health/live");
        request.Headers.Add(Logging.CorrelationHeader, "app-1234abcd");
        var echoed = await client.SendAsync(request);
        echoed.Headers.GetValues(Logging.CorrelationHeader).Single().Should().Be("app-1234abcd");
    }
}
