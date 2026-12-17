using Hally.Api.Common;
using Hally.Api.Features.Notifications;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.Health;

/// <summary>
/// "Yarın aşı var": the morning before a planned vaccine's date (which the parents copied from the doctor's card), the
/// people who see the child's health card get one reminder. Hally suggests no schedule; it only reminds of entered dates.
/// </summary>
public class VaccineDueJob(HallyDbContext db, NotificationPublisher publisher, TimeProvider clock)
{
    /// <summary>Family-local hour from which the reminder goes out.</summary>
    public const int Hour = 9;

    public async Task<int> RunAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var soon = DateOnly.FromDateTime(now.UtcDateTime).AddDays(2);
        var due = await db.Vaccines.AsNoTracking().Where(v => v.GivenOn == null && v.DueOn != null && v.DueOn <= soon && v.DueOn >= soon.AddDays(-3))
            .Join(db.Children.AsNoTracking().Where(c => c.PausedAt == null), v => v.ChildId, c => c.Id, (v, c) => new { Vaccine = v, Child = c })
            .ToListAsync(ct);
        var added = 0;
        foreach (var family in due.GroupBy(x => x.Vaccine.FamilyId))
        {
            var tz = await db.Families.AsNoTracking().Where(f => f.Id == family.Key).Select(f => f.TimeZoneId).FirstAsync(ct);
            var local = FamilyTimeZone.ToFamilyTime(now, tz);
            if (local.Hour < Hour)
            {
                continue;
            }

            var tomorrow = DateOnly.FromDateTime(local.DateTime).AddDays(1);
            var members = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == family.Key).ToListAsync(ct);
            foreach (var x in family.Where(x => x.Vaccine.DueOn == tomorrow))
            {
                // The health card's own rule: parents, and others only with the health permission.
                var ids = members.Where(m => m.Role != FamilyRole.Caregiver || (FamilyAudience.Hears(m, [x.Child.Id], now) && m.CanSeeHealth))
                    .Select(m => m.UserId).ToList();
                var users = await db.Users.AsNoTracking().Where(u => ids.Contains(u.Id)).Select(u => new { u.Id, u.Locale }).ToListAsync(ct);
                foreach (var u in users)
                {
                    if (await publisher.AddAsync(u.Id, family.Key, NotificationKind.VaccineDue,
                            Texts.Get(u.Locale, "vaccine.due.title", ("child", x.Child.FirstName), ("vaccine", x.Vaccine.Name)),
                            Texts.Get(u.Locale, "vaccine.due.body"), null, x.Child.Id, $"vaccine:due:{x.Vaccine.Id:N}:{tomorrow:yyyyMMdd}:{u.Id:N}", ct))
                    {
                        added++;
                    }
                }
            }
        }

        await db.SaveChangesAsync(ct);
        await publisher.FlushPushAsync(ct);
        return added;
    }
}
