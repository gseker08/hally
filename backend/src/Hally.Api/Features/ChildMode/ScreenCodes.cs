using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using Hally.Api.Common;
using Hally.Domain.ChildMode;
using Hally.Domain.Common;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Hally.Api.Features.ChildMode;

/// <summary>A one-time code for a parent to read out.</summary>
public record ScreenCodeDto(string Code, int Minutes);

/// <summary>A code the child's device accepted while it was offline, with the seconds it had counted at that moment.</summary>
public record UsedScreenCode(string Code, int UsedSeconds);

/// <summary>
/// Extra time for a child's device without internet: a parent's phone shows a six-digit code, the child types it, and the
/// device checks it on its own. Both sides compute the same code from the child's key (which the device got the last time
/// it was online), the day, the minutes and a serial number. The device uses each code once and reports it when it is back
/// online; only then does it become a <see cref="ScreenBonus"/>, so a code nobody used gives nothing.
/// The Flutter side is <c>offline_code.dart</c>; <see cref="Compute"/> must stay the same in both.
/// </summary>
public class ScreenCodes(HallyDbContext db, ExtraTime extraTime, IOptions<JwtOptions> jwt, TimeProvider clock)
{
    /// <summary>The only amounts a code can carry; the device tries exactly these.</summary>
    public static readonly int[] Minutes = [15, 30, 60];

    /// <summary>Codes a day for one child. Few valid codes at any time keep guessing hopeless.</summary>
    public const int MaxPerDay = 10;

    private const int KeepDays = 7;

    /// <summary>The child's key, derived so that nothing secret is stored; it only makes extra-time codes.</summary>
    public string Key(Guid childId) =>
        Convert.ToBase64String(HMACSHA256.HashData(Encoding.UTF8.GetBytes(jwt.Value.SigningKey), Encoding.UTF8.GetBytes($"screen-code:{childId:N}")));

    public static string Compute(string key, DateOnly day, int minutes, int serial)
    {
        var text = string.Create(CultureInfo.InvariantCulture, $"{day:yyyy-MM-dd}|{minutes}|{serial}");
        var hash = HMACSHA256.HashData(Convert.FromBase64String(key), Encoding.UTF8.GetBytes(text));
        var number = System.Buffers.Binary.BinaryPrimitives.ReadUInt32BigEndian(hash) % 1_000_000;
        return number.ToString("D6", CultureInfo.InvariantCulture);
    }

    public async Task<ScreenCodeDto> IssueAsync(Guid familyId, Guid childId, int minutes, Guid userId, CancellationToken ct)
    {
        if (!Minutes.Contains(minutes))
        {
            throw new DomainException("screen_code.minutes_invalid", "A code can give 15, 30 or 60 minutes.");
        }

        if (!await db.Children.AnyAsync(c => c.Id == childId && c.FamilyId == familyId, ct))
        {
            throw new NotFoundException("child.not_found", "Child not found.");
        }

        var now = clock.GetUtcNow();
        var tz = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.TimeZoneId).FirstAsync(ct);
        var today = FamilyTimeZone.LocalDate(now, tz);
        await db.ScreenCodes.Where(c => c.ChildId == childId && c.Day < today.AddDays(-KeepDays)).ExecuteDeleteAsync(ct);
        var serial = await db.ScreenCodes.CountAsync(c => c.ChildId == childId && c.Day == today, ct);
        if (serial >= MaxPerDay)
        {
            throw new DomainException("screen_code.daily_limit", $"At most {MaxPerDay} codes a day.");
        }

        var code = Compute(Key(childId), today, minutes, serial);
        db.ScreenCodes.Add(new ScreenCode(familyId, childId, today, serial, minutes, code, userId, now));
        await db.SaveChangesAsync(ct);
        return new ScreenCodeDto(code, minutes);
    }

    /// <summary>Turns codes the device used offline into extra time for the day they were made for. The app and the lock
    /// may both report the same code, so only the first one counts; unknown codes are ignored.</summary>
    public async Task RedeemAsync(Guid familyId, Guid childId, IReadOnlyList<UsedScreenCode> codes, DateOnly today, CancellationToken ct)
    {
        foreach (var used in codes)
        {
            var row = await db.ScreenCodes.AsNoTracking()
                .Where(c => c.ChildId == childId && c.FamilyId == familyId && c.Code == used.Code && c.RedeemedAt == null)
                .OrderByDescending(c => c.Day).FirstOrDefaultAsync(ct);
            if (row is null)
            {
                continue;
            }

            var now = clock.GetUtcNow();
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            var mine = await db.ScreenCodes.Where(c => c.Id == row.Id && c.RedeemedAt == null)
                .ExecuteUpdateAsync(s => s.SetProperty(c => c.RedeemedAt, now), ct);
            if (mine == 1)
            {
                if (row.Day == today)
                {
                    await extraTime.AddAsync(familyId, childId, today, row.Minutes, BonusSource.Parent, row.ByUserId, now, ct, used.UsedSeconds);
                }
                else
                {
                    db.ScreenBonuses.Add(new ScreenBonus(familyId, childId, row.Day, row.Minutes, BonusSource.Parent, row.ByUserId, now));
                }

                await db.SaveChangesAsync(ct);
            }

            await tx.CommitAsync(ct);
        }
    }
}
