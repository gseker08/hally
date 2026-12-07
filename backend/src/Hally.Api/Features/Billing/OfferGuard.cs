using Hally.Domain.Billing;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Billing;

/// <summary>Remembers which sign-ins already used the free trial or an invite code (see <see cref="UsedOffer"/>).</summary>
public static class OfferGuard
{
    public static async Task<List<string>> HashesAsync(HallyDbContext db, Guid userId, CancellationToken ct) =>
        (await db.ExternalLogins.AsNoTracking().Where(l => l.UserId == userId).Select(l => new { l.Provider, l.Subject }).ToListAsync(ct))
        .Select(l => UsedOffer.Hash(l.Provider, l.Subject)).ToList();

    public static async Task<bool> UsedAsync(HallyDbContext db, Guid userId, OfferKind kind, CancellationToken ct)
    {
        var hashes = await HashesAsync(db, userId, ct);
        return hashes.Count > 0 && await db.UsedOffers.AnyAsync(o => o.Kind == kind && hashes.Contains(o.IdentityHash), ct);
    }

    /// <summary>Adds the rows (not saved: the caller saves them with the change they belong to).</summary>
    public static async Task RecordAsync(HallyDbContext db, Guid userId, OfferKind kind, DateTimeOffset now, CancellationToken ct)
    {
        var hashes = await HashesAsync(db, userId, ct);
        var known = await db.UsedOffers.Where(o => o.Kind == kind && hashes.Contains(o.IdentityHash)).Select(o => o.IdentityHash).ToListAsync(ct);
        foreach (var hash in hashes.Except(known).Distinct())
        {
            db.UsedOffers.Add(new UsedOffer(hash, kind, now));
        }
    }
}
