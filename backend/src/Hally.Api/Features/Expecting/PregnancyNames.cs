using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Expecting;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Expecting;

public record NameVoteDto(string Name, bool Liked);

public record NameAddedDto(string Name, bool Mine);

/// <param name="Mine">The caller's own likes and passes (never anyone else's).</param>
/// <param name="Added">Names someone in the family added; they join everyone's cards.</param>
/// <param name="Matches">Names at least two people liked. Empty while only one person votes.</param>
/// <param name="Voters">How many people choose names for this pregnancy (the pregnant person and those who see everything).</param>
/// <param name="Chosen">The name decided for this baby, or null.</param>
public record PregnancyNamesDto(int Baby, IReadOnlyList<NameVoteDto> Mine, IReadOnlyList<NameAddedDto> Added, IReadOnlyList<string> Matches, int Voters,
    string? Chosen);

public record NameVoteRequest(int Baby, string Name, bool Liked);

public record AddNameRequest(int Baby, string Name);

/// <param name="Name">null to undecide.</param>
/// <param name="ShowAsNickname">Put the name where the nickname shows; otherwise it stays a surprise until the birth.</param>
public record ChooseNameRequest(int Baby, string? Name, bool ShowAsNickname = false);

/// <summary>
/// "İsim bulalım": the pregnant person and those they share everything with swipe names on their own phones. Each
/// person's likes and passes stay private; the family sees only the names at least two of them liked. The name list
/// itself ships with the app; the server only keeps the swipes, the family's own additions and the decision.
/// </summary>
public class PregnancyNameService(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock)
{
    /// <summary>Enough for a long search, small enough to stay a family's list.</summary>
    public const int MaxVotes = 3000;
    public const int MaxAdded = 100;

    public async Task<PregnancyNamesDto> GetAsync(Guid familyId, Guid id, int baby, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        CheckBaby(p, baby);
        return await BuildAsync(p, baby, userId, ct);
    }

    public async Task<PregnancyNamesDto> VoteAsync(Guid familyId, Guid id, NameVoteRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        CheckBaby(p, request.Baby);
        CheckActive(p);
        var key = BabyName.Key(BabyName.Clean(request.Name));
        var now = clock.GetUtcNow();
        var vote = await db.PregnancyNameVotes.FirstOrDefaultAsync(v => v.PregnancyId == id && v.UserId == userId && v.Baby == request.Baby && v.Key == key, ct);
        var wasLiked = vote?.Liked == true;
        if (vote is null)
        {
            if (await db.PregnancyNameVotes.CountAsync(v => v.PregnancyId == id && v.UserId == userId, ct) >= MaxVotes)
            {
                throw new DomainException("pregnancy.names_full", "That is a lot of names. Undo a few first.");
            }

            vote = new PregnancyNameVote(familyId, id, userId, request.Baby, request.Name, request.Liked, now);
            db.PregnancyNameVotes.Add(vote);
        }
        else
        {
            vote.Change(request.Liked, now);
        }

        await db.SaveChangesAsync(ct);
        if (request.Liked && !wasLiked)
        {
            await NotifyMatchAsync(p, request.Baby, vote.Name, key, userId, ct);
        }

        return await BuildAsync(p, request.Baby, userId, ct);
    }

    /// <summary>"Geri al": the last swipe is forgotten and the name comes back to the cards.</summary>
    public async Task<PregnancyNamesDto> UndoAsync(Guid familyId, Guid id, int baby, string name, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        CheckBaby(p, baby);
        var key = BabyName.Key(name);
        await db.PregnancyNameVotes.Where(v => v.PregnancyId == id && v.UserId == userId && v.Baby == baby && v.Key == key).ExecuteDeleteAsync(ct);
        return await BuildAsync(p, baby, userId, ct);
    }

    public async Task<PregnancyNamesDto> AddAsync(Guid familyId, Guid id, AddNameRequest request, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        CheckBaby(p, request.Baby);
        CheckActive(p);
        var added = new PregnancyNameAdded(familyId, id, request.Baby, request.Name, userId, clock.GetUtcNow());
        if (!await db.PregnancyNamesAdded.AnyAsync(a => a.PregnancyId == id && a.Baby == request.Baby && a.Key == added.Key, ct))
        {
            if (await db.PregnancyNamesAdded.CountAsync(a => a.PregnancyId == id, ct) >= MaxAdded)
            {
                throw new DomainException("pregnancy.names_full", "That is a lot of names. Remove a few first.");
            }

            db.PregnancyNamesAdded.Add(added);
            await db.SaveChangesAsync(ct);
        }

        return await BuildAsync(p, request.Baby, userId, ct);
    }

    /// <summary>Only the person who added a name can take it back out.</summary>
    public async Task<PregnancyNamesDto> RemoveAddedAsync(Guid familyId, Guid id, int baby, string name, Guid userId, CancellationToken ct)
    {
        var p = await FindFullAsync(familyId, id, userId, ct);
        CheckBaby(p, baby);
        var key = BabyName.Key(name);
        var added = await db.PregnancyNamesAdded.FirstOrDefaultAsync(a => a.PregnancyId == id && a.Baby == baby && a.Key == key, ct)
                    ?? throw new NotFoundException("pregnancy.name_not_found", "Not found.");
        if (added.AddedByUserId != userId)
        {
            throw new ForbiddenException("pregnancy.name_not_yours", "Only the person who added it can remove it.");
        }

        db.PregnancyNamesAdded.Remove(added);
        await db.SaveChangesAsync(ct);
        return await BuildAsync(p, baby, userId, ct);
    }

    /// <summary>"Bu isimde karar kıldık": anyone who chooses names can decide, or undecide.</summary>
    public async Task<PregnancyNamesDto> ChooseAsync(Guid familyId, Guid id, ChooseNameRequest request, Guid userId, CancellationToken ct)
    {
        var p = await db.Pregnancies.FirstOrDefaultAsync(x => x.Id == id && x.FamilyId == familyId, ct);
        if (p is null || p.ViewOf(userId) != PregnancyView.Full)
        {
            throw new NotFoundException("pregnancy.not_found", "Not found.");
        }

        CheckActive(p);
        p.ChooseName(request.Baby, request.Name, request.ShowAsNickname);
        await db.SaveChangesAsync(ct);
        return await BuildAsync(p, request.Baby, userId, ct);
    }

    /// <summary>Someone left the family or lost "Her şey": their swipes and additions on others' pregnancies go.</summary>
    public static async Task ForgetAsync(HallyDbContext db, Guid familyId, Guid userId, CancellationToken ct)
    {
        await db.PregnancyNameVotes.Where(v => v.FamilyId == familyId && v.UserId == userId).ExecuteDeleteAsync(ct);
        await db.PregnancyNamesAdded.Where(a => a.FamilyId == familyId && a.AddedByUserId == userId).ExecuteDeleteAsync(ct);
    }

    private static List<Guid> Voters(Pregnancy p) => [p.CarrierUserId, .. p.FullViewers.Where(u => u != p.CarrierUserId)];

    private async Task<PregnancyNamesDto> BuildAsync(Pregnancy p, int baby, Guid userId, CancellationToken ct)
    {
        var voters = Voters(p);
        var votes = await db.PregnancyNameVotes.AsNoTracking().Where(v => v.PregnancyId == p.Id && v.Baby == baby && voters.Contains(v.UserId))
            .Select(v => new { v.UserId, v.Name, v.Key, v.Liked, v.At }).ToListAsync(ct);
        var mine = votes.Where(v => v.UserId == userId).OrderBy(v => v.At).Select(v => new NameVoteDto(v.Name, v.Liked)).ToList();
        var matches = voters.Count < 2
            ? []
            : votes.Where(v => v.Liked).GroupBy(v => v.Key).Where(g => g.Select(v => v.UserId).Distinct().Count() >= 2)
                .OrderBy(g => g.Max(v => v.At)).Select(g => g.OrderBy(v => v.At).First().Name).ToList();
        var added = await db.PregnancyNamesAdded.AsNoTracking().Where(a => a.PregnancyId == p.Id && a.Baby == baby && voters.Contains(a.AddedByUserId))
            .OrderBy(a => a.At).Select(a => new NameAddedDto(a.Name, a.AddedByUserId == userId)).ToListAsync(ct);
        return new PregnancyNamesDto(baby, mine, added, matches, voters.Count, p.ChosenNameOf(baby));
    }

    /// <summary>The like that made a match: the others who liked it hear "Bir isimde buluştunuz".</summary>
    private async Task NotifyMatchAsync(Pregnancy p, int baby, string name, string key, Guid by, CancellationToken ct)
    {
        var voters = Voters(p);
        var likers = await db.PregnancyNameVotes.AsNoTracking()
            .Where(v => v.PregnancyId == p.Id && v.Baby == baby && v.Key == key && v.Liked && voters.Contains(v.UserId)).Select(v => v.UserId).Distinct()
            .ToListAsync(ct);
        if (likers.Count != 2)
        {
            return;
        }

        foreach (var u in await db.Users.AsNoTracking().Where(u => likers.Contains(u.Id) && u.Id != by).Select(u => new { u.Id, u.Locale }).ToListAsync(ct))
        {
            var babyName = (p.BabyCount > 1 ? p.NicknameOf(baby) : p.Nickname) ?? Texts.Get(u.Locale, "pregnancy.ourBaby");
            await publisher.AddAsync(u.Id, p.FamilyId, NotificationKind.PregnancyNameMatch, Texts.Get(u.Locale, "pregnancy.nameMatch.title", ("name", name)),
                Texts.Get(u.Locale, "pregnancy.nameMatch.body", ("baby", babyName)), null, p.Id, $"pregnancy.nameMatch:{p.Id:N}:{baby}:{key}:{u.Id:N}", ct);
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
    }

    private static void CheckBaby(Pregnancy p, int baby)
    {
        if (baby < 0 || baby >= p.BabyCount)
        {
            throw new DomainException("pregnancy.baby_invalid", "Choose which baby.");
        }
    }

    private static void CheckActive(Pregnancy p)
    {
        if (!p.Active)
        {
            throw new DomainException("pregnancy.closed", "This record is closed.");
        }
    }

    /// <summary>Names are for the pregnant person and those who see everything; to anyone else the pregnancy is a 404.</summary>
    private async Task<Pregnancy> FindFullAsync(Guid familyId, Guid id, Guid userId, CancellationToken ct)
    {
        var p = await db.Pregnancies.AsNoTracking().FirstOrDefaultAsync(x => x.Id == id && x.FamilyId == familyId, ct);
        return p is not null && p.ViewOf(userId) == PregnancyView.Full ? p : throw new NotFoundException("pregnancy.not_found", "Not found.");
    }
}

[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/pregnancies/{id:guid}/names")]
public class PregnancyNamesController(PregnancyNameService names) : ControllerBase
{
    [HttpGet]
    public Task<PregnancyNamesDto> Get(Guid familyId, Guid id, [FromQuery] int baby, CancellationToken ct) =>
        names.GetAsync(familyId, id, baby, User.UserId(), ct);

    [HttpPost("votes")]
    public Task<PregnancyNamesDto> Vote(Guid familyId, Guid id, NameVoteRequest request, CancellationToken ct) =>
        names.VoteAsync(familyId, id, request, User.UserId(), ct);

    [HttpDelete("votes")]
    public Task<PregnancyNamesDto> Undo(Guid familyId, Guid id, [FromQuery] int baby, [FromQuery] string name, CancellationToken ct) =>
        names.UndoAsync(familyId, id, baby, name, User.UserId(), ct);

    [HttpPost("added")]
    public Task<PregnancyNamesDto> Add(Guid familyId, Guid id, AddNameRequest request, CancellationToken ct) =>
        names.AddAsync(familyId, id, request, User.UserId(), ct);

    [HttpDelete("added")]
    public Task<PregnancyNamesDto> RemoveAdded(Guid familyId, Guid id, [FromQuery] int baby, [FromQuery] string name, CancellationToken ct) =>
        names.RemoveAddedAsync(familyId, id, baby, name, User.UserId(), ct);

    [HttpPut("chosen")]
    public Task<PregnancyNamesDto> Choose(Guid familyId, Guid id, ChooseNameRequest request, CancellationToken ct) =>
        names.ChooseAsync(familyId, id, request, User.UserId(), ct);
}
