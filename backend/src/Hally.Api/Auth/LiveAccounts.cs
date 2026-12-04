using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;

namespace Hally.Api.Auth;

/// <summary>An access token outlives a deleted account by up to its lifetime; this rejects it at once.
/// "Exists" is cached for a short while so a request costs no extra query; deleting an account evicts it.</summary>
public sealed class LiveAccounts(IMemoryCache cache)
{
    private static readonly TimeSpan Ttl = TimeSpan.FromMinutes(2);

    private static string Key(Guid userId) => $"live-account:{userId}";

    public async Task<bool> ExistsAsync(HallyDbContext db, Guid userId, CancellationToken ct)
    {
        if (cache.TryGetValue(Key(userId), out bool _)) return true;
        var exists = await db.Users.AsNoTracking().AnyAsync(u => u.Id == userId, ct);
        if (exists) cache.Set(Key(userId), true, Ttl);
        return exists;
    }

    public void Forget(Guid userId) => cache.Remove(Key(userId));
}
