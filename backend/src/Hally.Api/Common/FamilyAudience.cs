using Hally.Domain.Families;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Common;

/// <summary>Who in a family hears about an item through live events and notifications. The same rule as what they may
/// open: parents always; a caregiver (a relative too) only while their access lasts, and for an item about children only
/// when one of them is in the caregiver's list. An item about no child belongs to the whole family.</summary>
public static class FamilyAudience
{
    /// <summary>Leaves out caregivers whose end date passed. The job that removes them runs once an hour; until then
    /// nothing with content (chat text, notifications) may reach them.</summary>
    public static IQueryable<FamilyMember> WithAccess(this IQueryable<FamilyMember> members, DateTimeOffset now) =>
        members.Where(m => m.Role != FamilyRole.Caregiver || m.AccessUntil == null || m.AccessUntil > now);

    public static bool Hears(FamilyMember member, IReadOnlyCollection<Guid> childIds, DateTimeOffset now) =>
        member.Role != FamilyRole.Caregiver
        || (member.HasAccess(now) && (member.ChildIds.Count == 0 || childIds.Count == 0 || childIds.Any(member.ChildIds.Contains)));

    /// <summary>Medicines: as <see cref="Hears"/>, but a relative ("Aile üyesi") only with the health permission.</summary>
    public static bool HearsMedication(FamilyMember member, Guid childId, DateTimeOffset now) =>
        Hears(member, [childId], now) && (!member.IsRelative || member.CanSeeHealth);

    public static async Task<List<(Guid Id, string Locale)>> MedicationUsersAsync(HallyDbContext db, Guid familyId, Guid childId, DateTimeOffset now,
        CancellationToken ct)
    {
        var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).ToListAsync(ct);
        var ids = members.Where(m => HearsMedication(m, childId, now)).Select(m => m.UserId).ToList();
        var users = await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).Select(u => new { u.Id, u.Locale }).ToListAsync(ct);
        return users.Select(u => (u.Id, u.Locale)).ToList();
    }

    public static async Task<List<Guid>> UserIdsAsync(HallyDbContext db, Guid familyId, IReadOnlyCollection<Guid> childIds, DateTimeOffset now,
        CancellationToken ct)
    {
        var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == familyId).ToListAsync(ct);
        return members.Where(m => Hears(m, childIds, now)).Select(m => m.UserId).ToList();
    }

    public static async Task<List<(Guid Id, string Locale)>> UsersAsync(HallyDbContext db, Guid familyId, IReadOnlyCollection<Guid> childIds,
        DateTimeOffset now, CancellationToken ct)
    {
        var ids = await UserIdsAsync(db, familyId, childIds, now, ct);
        var users = await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).Select(u => new { u.Id, u.Locale }).ToListAsync(ct);
        return users.Select(u => (u.Id, u.Locale)).ToList();
    }
}
