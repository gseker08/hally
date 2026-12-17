using System.Text.Json;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Billing;
using Hally.Domain.Common;
using Hally.Domain.Expecting;
using Hally.Domain.Users;
using Hally.Infrastructure.Ai;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;

namespace Hally.Api.Features.Expecting;

/// <param name="Sex">"girl", "boy" or null for either.</param>
public record NameIdeasRequest(int Baby, string? Sex = null);

public record NameIdeaDto(string Name, string? Meaning);

public record NameIdeasDto(IReadOnlyList<NameIdeaDto> Names);

/// <summary>
/// "Benzer isimler" (Plus): a few names like the ones the caller liked. Only the liked and already-seen names go to the
/// AI service: nothing about the pregnancy, the family or anyone's health. The ideas are not stored; the app shows them
/// as cards and a swipe on one is an ordinary vote.
/// </summary>
public class PregnancyNameIdeaService(HallyDbContext db, IChatModel model, EntitlementService entitlements, IMemoryCache cache, TimeProvider clock)
{
    public const int PerDay = 10;
    private const int MaxIdeas = 8;
    private const int MaxLiked = 40;
    private const int MaxAvoid = 300;

    public async Task<NameIdeasDto> IdeasAsync(Guid familyId, Guid id, NameIdeasRequest request, Guid userId, CancellationToken ct)
    {
        var p = await db.Pregnancies.AsNoTracking().FirstOrDefaultAsync(x => x.Id == id && x.FamilyId == familyId, ct);
        if (p is null || p.ViewOf(userId) != PregnancyView.Full)
        {
            throw new NotFoundException("pregnancy.not_found", "Not found.");
        }

        if (request.Baby < 0 || request.Baby >= p.BabyCount)
        {
            throw new DomainException("pregnancy.baby_invalid", "Choose which baby.");
        }

        await entitlements.EnsureFeatureAsync(familyId, PaywallTriggers.NameIdeas, ct);

        var votes = await db.PregnancyNameVotes.AsNoTracking()
            .Where(v => v.PregnancyId == id && v.UserId == userId && v.Baby == request.Baby)
            .OrderByDescending(v => v.At)
            .Select(v => new { v.Name, v.Key, v.Liked })
            .ToListAsync(ct);
        var liked = votes.Where(v => v.Liked).Take(MaxLiked).Select(v => v.Name).ToList();
        if (liked.Count == 0)
        {
            throw new DomainException("pregnancy.ideas_need_likes", "Like a few names first.");
        }

        var added = await db.PregnancyNamesAdded.AsNoTracking()
            .Where(a => a.PregnancyId == id && a.Baby == request.Baby)
            .Select(a => new { a.Name, a.Key })
            .ToListAsync(ct);
        var seen = votes.Select(v => v.Key).Concat(added.Select(a => a.Key)).ToHashSet();

        var day = DateOnly.FromDateTime(clock.GetUtcNow().UtcDateTime);
        var countKey = $"name-ideas:{userId:N}:{day:yyyyMMdd}";
        var used = cache.GetOrCreate(countKey, e =>
        {
            e.AbsoluteExpirationRelativeToNow = TimeSpan.FromDays(1);
            return new int[1];
        })!;
        lock (used)
        {
            if (used[0] >= PerDay)
            {
                throw new DomainException("pregnancy.ideas_limit", "That is enough ideas for today. Try again tomorrow.");
            }

            used[0]++;
        }

        var locale = Locales.Normalize(await db.Users.AsNoTracking().Where(u => u.Id == userId).Select(u => u.Locale).FirstAsync(ct));
        var sex = request.Sex is "girl" or "boy" ? request.Sex : "any";
        var avoid = votes.Where(v => !v.Liked).Take(MaxAvoid).Select(v => v.Name).Concat(added.Select(a => a.Name)).ToList();
        var ask = JsonSerializer.Serialize(new { liked, avoid, sex, meaningLanguage = locale });
        var completion = await model.CompleteAsync(
            [
                new ChatTurn("system", Prompt),
                new ChatTurn("user", ask),
            ],
            [],
            ct);
        return new NameIdeasDto(Parse(completion.Content, seen));
    }

    private const string Prompt =
        "You suggest first names for a baby. The user sends JSON: liked (names the parent liked), avoid (names already seen), "
        + "sex (girl, boy or any) and meaningLanguage (a language code). Suggest 8 real given names that feel similar to the liked "
        + "ones in sound, length, style or origin, that are used in Türkiye and written with Turkish spelling. Never repeat a liked "
        + "or avoided name. For each give a short general meaning (at most 6 words) in meaningLanguage; no religious, medical or "
        + "fortune-telling claims. Reply with JSON only: {\"names\":[{\"name\":\"...\",\"meaning\":\"...\"}]}";

    /// <summary>Keeps only clean, new names; anything the model got wrong is dropped, not shown.</summary>
    internal static List<NameIdeaDto> Parse(string? content, ISet<string> seen)
    {
        var ideas = new List<NameIdeaDto>();
        if (string.IsNullOrWhiteSpace(content))
        {
            return ideas;
        }

        var start = content.IndexOf('{');
        var end = content.LastIndexOf('}');
        if (start < 0 || end <= start)
        {
            return ideas;
        }

        try
        {
            using var json = JsonDocument.Parse(content[start..(end + 1)]);
            if (!json.RootElement.TryGetProperty("names", out var names) || names.ValueKind != JsonValueKind.Array)
            {
                return ideas;
            }

            var keys = new HashSet<string>(seen);
            foreach (var n in names.EnumerateArray())
            {
                if (n.ValueKind != JsonValueKind.Object || !n.TryGetProperty("name", out var raw) || raw.ValueKind != JsonValueKind.String)
                {
                    continue;
                }

                string name;
                try
                {
                    name = BabyName.Clean(raw.GetString()!);
                }
                catch (DomainException)
                {
                    continue;
                }

                if (!keys.Add(BabyName.Key(name)))
                {
                    continue;
                }

                var meaning = n.TryGetProperty("meaning", out var m) && m.ValueKind == JsonValueKind.String ? m.GetString()?.Trim() : null;
                if (meaning is { Length: > 80 })
                {
                    meaning = meaning[..80].TrimEnd() + "…";
                }

                ideas.Add(new NameIdeaDto(name, string.IsNullOrEmpty(meaning) ? null : meaning));
                if (ideas.Count == MaxIdeas)
                {
                    break;
                }
            }
        }
        catch (JsonException)
        {
            // A broken answer gives no ideas rather than an error card.
        }

        return ideas;
    }
}

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/pregnancies/{id:guid}/names/ideas")]
public class PregnancyNameIdeasController(PregnancyNameIdeaService ideas) : ControllerBase
{
    [HttpPost]
    [Consents.RequiresAiConsent]
    public Task<NameIdeasDto> Ideas(Guid familyId, Guid id, NameIdeasRequest request, CancellationToken ct) =>
        ideas.IdeasAsync(familyId, id, request, User.UserId(), ct);
}
