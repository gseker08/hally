using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Hally.Infrastructure.Ai;

public class AiOptions
{
    public const string Section = "Ai";
    /// <summary>OpenAI-compatible base URL, e.g. https://api.openai.com/v1</summary>
    public string BaseUrl { get; set; } = string.Empty;
    public string ApiKey { get; set; } = string.Empty;
    public string VisionModel { get; set; } = string.Empty;

    /// <summary>Model for the assistant chat (tool calling). Falls back to <see cref="VisionModel"/>.</summary>
    public string ChatModel { get; set; } = string.Empty;

    /// <summary>Speech-to-text model for voice messages (OpenAI-compatible /audio/transcriptions).</summary>
    public string TranscribeModel { get; set; } = "gpt-4o-mini-transcribe";
    public int TimeoutSeconds { get; set; } = 60;

    /// <summary>Reasoning models (gpt-5*, gpt-6*, o*) reject <c>temperature</c> and need <c>reasoning_effort</c>; in Chat
    /// Completions they only call tools with effort "none". Empty = automatic ("none" for reasoning models, temperature
    /// for the others); "off" = always send temperature; any other value is sent as reasoning_effort.</summary>
    public string ReasoningEffort { get; set; } = string.Empty;

    /// <summary>Optional image <c>detail</c> (low, high, auto) for photo reading. Empty = provider default.</summary>
    public string ImageDetail { get; set; } = string.Empty;

    /// <summary>Longest side, in pixels, of photos sent for reading. Larger photos are scaled down first (the stored
    /// original is untouched): fewer image tokens and faster uploads; a phone photo of a page stays readable.</summary>
    public int MaxImageSide { get; set; } = 1600;

    public bool IsConfigured => !string.IsNullOrWhiteSpace(BaseUrl) && !string.IsNullOrWhiteSpace(ApiKey) && !string.IsNullOrWhiteSpace(VisionModel);
}

public record ImagePart(byte[] Content, string ContentType)
{
    public bool IsPdf => ContentType == "application/pdf";
}

/// <summary>A structured-output request: system rules, untrusted user content, optional images and a JSON schema.
/// <paramref name="SystemPrompt"/> must stay the same for every family (the provider caches that prefix);
/// <paramref name="Context"/> carries what changes per family and day (today's date, children's names).</summary>
public record StructuredRequest(string SystemPrompt, string UserContent, IReadOnlyList<ImagePart> Images, string SchemaName, JsonObject Schema,
    string? Context = null);

public class AiUnavailableException(string message, Exception? inner = null) : Exception(message, inner);

/// <summary>Multimodal model that returns JSON matching a schema. Swap providers behind this interface.</summary>
public interface IVisionModel
{
    Task<JsonDocument> CompleteJsonAsync(StructuredRequest request, CancellationToken ct);
}

/// <summary>Request settings that differ between model families, and the usage log.</summary>
public static class AiRequest
{
    private static readonly string[] ReasoningPrefixes = ["gpt-5", "gpt-6", "o1", "o3", "o4"];

    public static bool IsReasoningModel(string model) =>
        ReasoningPrefixes.Any(p => model.Trim().StartsWith(p, StringComparison.OrdinalIgnoreCase)) &&
        !model.Contains("-chat", StringComparison.OrdinalIgnoreCase);

    /// <summary>Sets either temperature or reasoning_effort (sending temperature to a reasoning model is a 400).</summary>
    public static void ApplySampling(JsonObject body, AiOptions o, string model, double temperature)
    {
        var effort = o.ReasoningEffort.Trim();
        if (effort.Equals("off", StringComparison.OrdinalIgnoreCase) || (effort.Length == 0 && !IsReasoningModel(model)))
        {
            body["temperature"] = temperature;
            return;
        }

        body["reasoning_effort"] = effort.Length == 0 ? "none" : effort;
    }

    /// <summary>OpenAI routes requests with the same key to the same cache. Other compatible providers may reject
    /// unknown fields, so only OpenAI gets it.</summary>
    public static void ApplyCacheKey(JsonObject body, AiOptions o, string key)
    {
        if (o.BaseUrl.Contains("api.openai.com", StringComparison.OrdinalIgnoreCase))
        {
            body["prompt_cache_key"] = key;
        }
    }

    public static (int Prompt, int Cached, int Completion) Usage(JsonElement root)
    {
        if (!root.TryGetProperty("usage", out var u) || u.ValueKind != JsonValueKind.Object)
        {
            return (0, 0, 0);
        }

        static int Int(JsonElement e, string name) => e.ValueKind == JsonValueKind.Object && e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetInt32() : 0;
        var cached = u.TryGetProperty("prompt_tokens_details", out var d) ? Int(d, "cached_tokens") : 0;
        return (Int(u, "prompt_tokens"), cached, Int(u, "completion_tokens"));
    }
}

internal static class ErrorBody
{
    /// <summary>First part of a provider's error response (e.g. "model not found", "invalid api key"), for logs.</summary>
    public static async Task<string> ReadAsync(HttpResponseMessage response, CancellationToken ct)
    {
        try
        {
            var body = await response.Content.ReadAsStringAsync(ct);
            return body.Length <= 500 ? body : body[..500];
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or IOException)
        {
            return string.Empty;
        }
    }
}

/// <summary>Calls any OpenAI-compatible /chat/completions endpoint with json_schema structured output.</summary>
public class OpenAiCompatibleVisionModel(HttpClient http, IOptions<AiOptions> options, ILogger<OpenAiCompatibleVisionModel> logger) : IVisionModel
{
    public async Task<JsonDocument> CompleteJsonAsync(StructuredRequest request, CancellationToken ct)
    {
        var o = options.Value;
        if (!o.IsConfigured)
        {
            throw new AiUnavailableException("AI provider is not configured (Ai:BaseUrl, Ai:ApiKey, Ai:VisionModel).");
        }

        var content = new JsonArray { new JsonObject { ["type"] = "text", ["text"] = request.UserContent } };
        var pdfIndex = 0;
        foreach (var image in request.Images)
        {
            var dataUrl = $"data:{image.ContentType};base64,{Convert.ToBase64String(image.Content)}";
            content.Add(image.IsPdf
                ? new JsonObject
                {
                    // OpenAI-compatible document input: the provider reads the PDF's text and page images.
                    ["type"] = "file",
                    ["file"] = new JsonObject { ["filename"] = $"document-{++pdfIndex}.pdf", ["file_data"] = dataUrl },
                }
                : new JsonObject
                {
                    ["type"] = "image_url",
                    ["image_url"] = string.IsNullOrWhiteSpace(o.ImageDetail)
                        ? new JsonObject { ["url"] = dataUrl }
                        : new JsonObject { ["url"] = dataUrl, ["detail"] = o.ImageDetail.Trim() },
                });
        }

        // Fixed rules first and unchanged (schema + system prompt = the cached prefix), then the family's context,
        // then the content itself.
        var messages = new JsonArray { new JsonObject { ["role"] = "system", ["content"] = request.SystemPrompt } };
        if (!string.IsNullOrWhiteSpace(request.Context))
        {
            messages.Add(new JsonObject { ["role"] = "system", ["content"] = request.Context });
        }

        messages.Add(new JsonObject { ["role"] = "user", ["content"] = content });
        var body = new JsonObject
        {
            ["model"] = o.VisionModel,
            ["messages"] = messages,
            ["response_format"] = new JsonObject
            {
                ["type"] = "json_schema",
                ["json_schema"] = new JsonObject { ["name"] = request.SchemaName, ["strict"] = true, ["schema"] = request.Schema.DeepClone() },
            },
        };
        AiRequest.ApplySampling(body, o, o.VisionModel, 0);
        AiRequest.ApplyCacheKey(body, o, $"hally-{request.SchemaName}");

        using var message = new HttpRequestMessage(HttpMethod.Post, $"{o.BaseUrl.TrimEnd('/')}/chat/completions")
        {
            Content = JsonContent.Create(body),
        };
        message.Headers.Authorization = new AuthenticationHeaderValue("Bearer", o.ApiKey.Trim());

        try
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromSeconds(o.TimeoutSeconds));
            using var response = await http.SendAsync(message, cts.Token);
            if (!response.IsSuccessStatusCode)
            {
                logger.LogWarning("AI provider returned {Status}: {Body}", (int)response.StatusCode, await ErrorBody.ReadAsync(response, cts.Token));
                throw new AiUnavailableException($"AI provider returned {(int)response.StatusCode}.");
            }

            using var json = await JsonDocument.ParseAsync(await response.Content.ReadAsStreamAsync(cts.Token), cancellationToken: cts.Token);
            var (prompt, cached, completion) = AiRequest.Usage(json.RootElement);
            logger.LogInformation("AI read {Model}: {Prompt} prompt tokens ({Cached} cached), {Completion} completion tokens, {Images} file(s)",
                o.VisionModel, prompt, cached, completion, request.Images.Count);
            var text = json.RootElement.GetProperty("choices")[0].GetProperty("message").GetProperty("content").GetString();
            return JsonDocument.Parse(text ?? "{}");
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or JsonException or KeyNotFoundException)
        {
            throw new AiUnavailableException("AI provider call failed.", ex);
        }
    }
}

/// <summary>Turns a recording into text. Swap providers behind this interface.</summary>
public interface ITranscriber
{
    /// <param name="language">ISO 639-1 hint (e.g. "tr"), or null to detect.</param>
    Task<string> TranscribeAsync(byte[] audio, string contentType, string? language, CancellationToken ct);
}

/// <summary>Calls an OpenAI-compatible /audio/transcriptions endpoint.</summary>
public class OpenAiCompatibleTranscriber(HttpClient http, IOptions<AiOptions> options, ILogger<OpenAiCompatibleTranscriber> logger) : ITranscriber
{
    public async Task<string> TranscribeAsync(byte[] audio, string contentType, string? language, CancellationToken ct)
    {
        var o = options.Value;
        if (string.IsNullOrWhiteSpace(o.BaseUrl) || string.IsNullOrWhiteSpace(o.ApiKey) || string.IsNullOrWhiteSpace(o.TranscribeModel))
        {
            throw new AiUnavailableException("Transcription is not configured (Ai:BaseUrl, Ai:ApiKey, Ai:TranscribeModel).");
        }

        var extension = contentType switch { "audio/ogg" => "ogg", "audio/webm" => "webm", "audio/aac" => "aac", _ => "m4a" };
        using var form = new MultipartFormDataContent();
        var file = new ByteArrayContent(audio);
        file.Headers.ContentType = new MediaTypeHeaderValue(contentType);
        form.Add(file, "file", $"voice.{extension}");
        form.Add(new StringContent(o.TranscribeModel), "model");
        form.Add(new StringContent("json"), "response_format");
        if (!string.IsNullOrWhiteSpace(language))
        {
            form.Add(new StringContent(language), "language");
        }

        using var message = new HttpRequestMessage(HttpMethod.Post, $"{o.BaseUrl.TrimEnd('/')}/audio/transcriptions") { Content = form };
        message.Headers.Authorization = new AuthenticationHeaderValue("Bearer", o.ApiKey.Trim());
        try
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromSeconds(o.TimeoutSeconds));
            using var response = await http.SendAsync(message, cts.Token);
            if (!response.IsSuccessStatusCode)
            {
                logger.LogWarning("Transcription provider returned {Status}: {Body}", (int)response.StatusCode, await ErrorBody.ReadAsync(response, cts.Token));
                throw new AiUnavailableException($"Transcription provider returned {(int)response.StatusCode}.");
            }

            using var json = await JsonDocument.ParseAsync(await response.Content.ReadAsStreamAsync(cts.Token), cancellationToken: cts.Token);
            return json.RootElement.GetProperty("text").GetString()?.Trim() ?? "";
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or JsonException or KeyNotFoundException)
        {
            throw new AiUnavailableException("Transcription provider call failed.", ex);
        }
    }
}
