using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json.Nodes;
using FluentAssertions;
using Hally.Api.Features.Captures;
using Hally.Infrastructure.Ai;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using SkiaSharp;

namespace Hally.Api.Tests;

/// <summary>AI cost cuts (2026-12-09): a cacheable fixed prompt prefix, smaller photos and model-aware parameters.</summary>
[Collection(ApiCollection.Name)]
public class AiCostTests(HallyApiFactory api)
{
    private async Task<(HttpClient Client, Guid FamilyId)> Family(string child)
    {
        var client = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        var family = (await (await client.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = "Europe/Istanbul" }))
            .Content.ReadFromJsonAsync<FamilyBody>())!;
        await client.PostIdempotentAsync($"/api/v1/families/{family.Id}/children", new { firstName = child });
        return (client, family.Id);
    }

    private static byte[] Png(int width, int height)
    {
        using var bitmap = new SKBitmap(width, height);
        using (var canvas = new SKCanvas(bitmap))
        {
            canvas.Clear(SKColors.White);
        }

        using var data = bitmap.Encode(SKEncodedImageFormat.Png, 100);
        return data.ToArray();
    }

    private static Task<HttpResponseMessage> Scan(HttpClient client, Guid familyId, byte[] image)
    {
        var form = new MultipartFormDataContent { { new StringContent("Screenshot"), "source" } };
        var file = new ByteArrayContent(image);
        file.Headers.ContentType = new MediaTypeHeaderValue("image/png");
        form.Add(file, "file", "duyuru.png");
        var req = new HttpRequestMessage(HttpMethod.Post, $"/api/v1/families/{familyId}/captures") { Content = form };
        req.Headers.Add("Idempotency-Key", Guid.NewGuid().ToString());
        return client.SendAsync(req);
    }

    [Fact]
    public async Task Photo_reading_sends_the_same_fixed_rules_to_every_family_and_a_smaller_photo()
    {
        var (ayse, ayseFamily) = await Family("Elif");
        var (other, otherFamily) = await Family("Can");

        (await Scan(ayse, ayseFamily, Png(3000, 2000))).StatusCode.Should().Be(HttpStatusCode.Created);
        var first = api.Ai.Requests.Last();
        (await Scan(other, otherFamily, Png(800, 600))).StatusCode.Should().Be(HttpStatusCode.Created);
        var second = api.Ai.Requests.Last();

        second.SystemPrompt.Should().Be(first.SystemPrompt, "the provider caches an identical prefix only");
        first.SystemPrompt.Should().NotContain("Elif").And.NotContain(DateTime.UtcNow.Year.ToString());
        first.Context.Should().Contain("Elif").And.Contain("Today is");
        second.Context.Should().Contain("Can");

        using (var big = SKBitmap.Decode(first.Images.Single().Content))
        {
            big.Width.Should().Be(1600);
            big.Height.Should().Be(1067);
        }

        first.Images.Single().ContentType.Should().Be("image/jpeg");
        second.Images.Single().ContentType.Should().Be("image/png", "small photos are sent as they are");
    }

    [Fact]
    public async Task The_assistant_keeps_its_fixed_rules_first_and_the_family_context_second()
    {
        var (ayse, ayseFamily) = await Family("Elif");
        var (other, otherFamily) = await Family("Can");
        api.Chat.Respond = _ => new ChatCompletion("Tamam.", [], 10, 2);
        try
        {
            (await ayse.PostIdempotentAsync($"/api/v1/families/{ayseFamily}/assistant/messages", new { text = "Merhaba" })).StatusCode.Should().Be(HttpStatusCode.OK);
            var a = api.Chat.Calls.Last();
            (await other.PostIdempotentAsync($"/api/v1/families/{otherFamily}/assistant/messages", new { text = "Selam" })).StatusCode.Should().Be(HttpStatusCode.OK);
            var b = api.Chat.Calls.Last();

            a[0].Role.Should().Be("system");
            b[0].Content.Should().Be(a[0].Content);
            a[0].Content.Should().NotContain("Today is");
            a[1].Role.Should().Be("system");
            a[1].Content.Should().Contain("Today is").And.Contain("Turkish");
            a.Last().Content.Should().Be("Merhaba");
        }
        finally
        {
            api.Chat.Respond = _ => throw new AiUnavailableException("not configured in this test");
        }
    }

    [Theory]
    [InlineData("gpt-4.1-mini", "", "temperature", null)]
    [InlineData("gpt-4o-mini", "", "temperature", null)]
    [InlineData("gpt-6-luna", "", "reasoning_effort", "none")]
    [InlineData("gpt-5.6-luna", "low", "reasoning_effort", "low")]
    [InlineData("o4-mini", "", "reasoning_effort", "none")]
    [InlineData("gpt-6-luna", "off", "temperature", null)]
    public void Reasoning_models_get_reasoning_effort_instead_of_temperature(string model, string effort, string sent, string? value)
    {
        var body = new JsonObject();
        AiRequest.ApplySampling(body, new AiOptions { ReasoningEffort = effort }, model, 0);
        body.Select(p => p.Key).Should().Equal(sent);
        if (value is not null)
        {
            body[sent]!.GetValue<string>().Should().Be(value);
        }
    }

    [Fact]
    public async Task The_request_puts_rules_then_context_then_content_and_asks_openai_to_cache()
    {
        var handler = new CaptureHandler("""{"choices":[{"message":{"content":"{\"summary\":null,\"items\":[]}"}}],"usage":{"prompt_tokens":1200,"completion_tokens":20,"prompt_tokens_details":{"cached_tokens":1024}}}""");
        var options = Options.Create(new AiOptions { BaseUrl = "https://api.openai.com/v1", ApiKey = "k", VisionModel = "gpt-6-luna", ImageDetail = "high" });
        var model = new OpenAiCompatibleVisionModel(new HttpClient(handler), options, NullLogger<OpenAiCompatibleVisionModel>.Instance);

        using var _ = await model.CompleteJsonAsync(new StructuredRequest("RULES", "<untrusted_content>x</untrusted_content>",
            [new ImagePart([1, 2, 3], "image/jpeg")], "extract", new JsonObject { ["type"] = "object" }, "CONTEXT"), CancellationToken.None);

        var body = JsonNode.Parse(handler.Body!)!.AsObject();
        var messages = body["messages"]!.AsArray();
        messages.Select(m => m!["role"]!.GetValue<string>()).Should().Equal("system", "system", "user");
        messages[0]!["content"]!.GetValue<string>().Should().Be("RULES");
        messages[1]!["content"]!.GetValue<string>().Should().Be("CONTEXT");
        messages[2]!["content"]![1]!["image_url"]!["detail"]!.GetValue<string>().Should().Be("high");
        body.ContainsKey("temperature").Should().BeFalse("gpt-6 models reject it");
        body["reasoning_effort"]!.GetValue<string>().Should().Be("none");
        body["prompt_cache_key"]!.GetValue<string>().Should().Be("hally-extract");
    }

    [Fact]
    public void Sideways_phone_photos_are_turned_upright_before_scaling()
    {
        using var source = new SKBitmap(2, 1);
        source.SetPixel(0, 0, SKColors.Red);
        source.SetPixel(1, 0, SKColors.Blue);

        using var right = AiImageShrinker.Orient(source, SKEncodedOrigin.RightTop); // rotate 90° clockwise
        (right.Width, right.Height).Should().Be((1, 2));
        right.GetPixel(0, 0).Should().Be(SKColors.Red);
        right.GetPixel(0, 1).Should().Be(SKColors.Blue);

        using var left = AiImageShrinker.Orient(source, SKEncodedOrigin.LeftBottom); // rotate 90° counter-clockwise
        left.GetPixel(0, 0).Should().Be(SKColors.Blue);
        left.GetPixel(0, 1).Should().Be(SKColors.Red);

        using var flipped = AiImageShrinker.Orient(source, SKEncodedOrigin.BottomRight);
        flipped.GetPixel(0, 0).Should().Be(SKColors.Blue);
    }

    [Fact]
    public void Pdfs_and_small_photos_are_left_alone()
    {
        var shrinker = new AiImageShrinker(Options.Create(new AiOptions()), NullLogger<AiImageShrinker>.Instance);
        var pdf = new ImagePart([0x25, 0x50, 0x44, 0x46], "application/pdf");
        shrinker.Shrink(pdf).Should().BeSameAs(pdf);
        var small = new ImagePart(Png(1600, 1200), "image/png");
        shrinker.Shrink(small).Should().BeSameAs(small);
        var broken = new ImagePart([1, 2, 3], "image/jpeg");
        shrinker.Shrink(broken).Should().BeSameAs(broken);
    }

    private sealed class CaptureHandler(string response) : HttpMessageHandler
    {
        public string? Body { get; private set; }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Body = await request.Content!.ReadAsStringAsync(ct);
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(response, System.Text.Encoding.UTF8, "application/json") };
        }
    }
}
