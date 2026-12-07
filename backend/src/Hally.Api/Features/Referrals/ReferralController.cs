using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Billing;
using Hally.Api.Features.Notifications;
using Hally.Domain.Billing;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Notifications;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Hally.Api.Features.Referrals;

/// <param name="Code">This family's code to share.</param>
/// <param name="Joined">Families that joined with it.</param>
/// <param name="GiftedDays">Plus days this family got from invites (both ways).</param>
/// <param name="GiftUntil">Gifted Plus runs until then; null when none runs now.</param>
/// <param name="CanRedeem">This family is new enough and was not invited yet: it may type someone's code.</param>
/// <param name="InvitedBy">The family whose code this family used.</param>
public record ReferralDto(string Code, int Joined, int GiftedDays, DateTimeOffset? GiftUntil, bool CanRedeem, string? InvitedBy, int Days);

public record RedeemRequest(string Code);

/// <summary>
/// "Arkadaş aileni davet et, katılınca ikinize 1 ay Plus". A new family types an invite code in its first
/// <see cref="BillingOptions.ReferralWindowDays"/> days; both families get <see cref="BillingOptions.ReferralDays"/> of
/// gifted Plus. Parents only: a gift changes the family's plan.
/// </summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/referral")]
public class ReferralController(HallyDbContext db, NotificationPublisher publisher, IOptions<BillingOptions> options, TimeProvider clock,
    ILogger<ReferralController> logger) : ControllerBase
{
    private BillingOptions O => options.Value;

    [HttpGet]
    public async Task<ReferralDto> Get(Guid familyId, CancellationToken ct)
    {
        var family = await db.Families.FirstAsync(f => f.Id == familyId, ct);
        if (family.ReferralCode is null)
        {
            await SetCodeAsync(family, ct);
        }

        return await BuildAsync(family, ct);
    }

    [HttpPost("redeem")]
    [Idempotent]
    public async Task<ReferralDto> Redeem(Guid familyId, RedeemRequest request, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var family = await db.Families.FirstAsync(f => f.Id == familyId, ct);
        var code = Referral.Normalize(request.Code) ?? throw new DomainException("referral.code_invalid", "That is not an invite code.");
        var inviter = await db.Families.FirstOrDefaultAsync(f => f.ReferralCode == code, ct)
                      ?? throw new DomainException("referral.code_invalid", "No family has this invite code.");
        if (inviter.Id == familyId)
        {
            throw new DomainException("referral.own_family", "A family cannot use its own invite code.");
        }

        if (await db.Referrals.AnyAsync(r => r.ReferredFamilyId == familyId, ct))
        {
            throw new DomainException("referral.already_used", "This family already used an invite code.");
        }

        // The same Google/Apple account gets an invite gift once, even after deleting its account and starting over.
        if (await OfferGuard.UsedAsync(db, User.UserId(), OfferKind.Referral, ct))
        {
            throw new DomainException("referral.already_used", "This account already used an invite code.");
        }

        if (now - family.CreatedAt > TimeSpan.FromDays(O.ReferralWindowDays))
        {
            throw new DomainException("referral.too_late", $"Invite codes are for families in their first {O.ReferralWindowDays} days.");
        }

        // Two families that invited each other would get a month each time: only the first direction counts.
        if (await db.Referrals.AnyAsync(r => r.ReferrerFamilyId == familyId && r.ReferredFamilyId == inviter.Id, ct))
        {
            throw new DomainException("referral.already_used", "These families are already linked by an invite.");
        }

        var yearAgo = now.AddDays(-365);
        var inviterRewarded = await db.Referrals.CountAsync(r => r.ReferrerFamilyId == inviter.Id && r.ReferrerRewarded && r.CreatedAt > yearAgo, ct)
                              < O.ReferralMaxPerYear;
        var length = TimeSpan.FromDays(Math.Clamp(O.ReferralDays, 1, 365));
        (await SubscriptionOfAsync(familyId, ct)).AddGift(length, now);
        if (inviterRewarded)
        {
            (await SubscriptionOfAsync(inviter.Id, ct)).AddGift(length, now);
        }

        db.Referrals.Add(new Referral(inviter.Id, familyId, User.UserId(), inviterRewarded, now));
        await OfferGuard.RecordAsync(db, User.UserId(), OfferKind.Referral, now, ct);
        await db.SaveChangesAsync(ct);
        await NotifyInviterAsync(inviter.Id, family, inviterRewarded, ct);
        return await BuildAsync(family, ct);
    }

    private async Task<Subscription> SubscriptionOfAsync(Guid familyId, CancellationToken ct)
    {
        var sub = await db.Subscriptions.FirstOrDefaultAsync(s => s.FamilyId == familyId, ct);
        if (sub is null)
        {
            sub = new Subscription(familyId);
            db.Subscriptions.Add(sub);
        }

        return sub;
    }

    private async Task SetCodeAsync(Family family, CancellationToken ct)
    {
        for (var attempt = 0; ; attempt++)
        {
            var code = Referral.NewCode();
            if (await db.Families.AnyAsync(f => f.ReferralCode == code, ct))
            {
                continue;
            }

            family.SetReferralCode(code);
            try
            {
                await db.SaveChangesAsync(ct);
                return;
            }
            catch (DbUpdateException) when (attempt < 3)
            {
                // Someone took the same code in the meantime (or another request gave this family one): read it again.
                await db.Entry(family).ReloadAsync(ct);
                if (family.ReferralCode is not null)
                {
                    return;
                }
            }
        }
    }

    private async Task<ReferralDto> BuildAsync(Family family, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var days = Math.Clamp(O.ReferralDays, 1, 365);
        var sent = await db.Referrals.AsNoTracking().Where(r => r.ReferrerFamilyId == family.Id).Select(r => r.ReferrerRewarded).ToListAsync(ct);
        var received = await db.Referrals.AsNoTracking().Where(r => r.ReferredFamilyId == family.Id).Select(r => r.ReferrerFamilyId).FirstOrDefaultAsync(ct);
        var invitedBy = received == Guid.Empty ? null : await db.Families.AsNoTracking().Where(f => f.Id == received).Select(f => f.Name).FirstOrDefaultAsync(ct);
        var giftUntil = await db.Subscriptions.AsNoTracking().Where(s => s.FamilyId == family.Id).Select(s => s.GiftUntil).FirstOrDefaultAsync(ct);
        var canRedeem = received == Guid.Empty && now - family.CreatedAt <= TimeSpan.FromDays(O.ReferralWindowDays);
        return new ReferralDto(family.ReferralCode!, sent.Count, (sent.Count(x => x) + (received == Guid.Empty ? 0 : 1)) * days,
            giftUntil > now ? giftUntil : null, canRedeem, invitedBy, days);
    }

    private async Task NotifyInviterAsync(Guid inviterId, Family joined, bool rewarded, CancellationToken ct)
    {
        try
        {
            var parents = await db.FamilyMembers.AsNoTracking().Where(m => m.FamilyId == inviterId && m.Role != FamilyRole.Caregiver)
                .Join(db.Users.AsNoTracking(), m => m.UserId, u => u.Id, (m, u) => new { u.Id, u.Locale }).ToListAsync(ct);
            foreach (var p in parents)
            {
                var lang = Locales.Normalize(p.Locale);
                await publisher.AddAsync(p.Id, inviterId, NotificationKind.ReferralJoined,
                    Texts.Get(lang, "referral.joined.title", ("family", joined.Name)),
                    Texts.Get(lang, rewarded ? "referral.joined.body" : "referral.joined.body_capped", ("family", joined.Name)),
                    null, null, $"referral:{joined.Id:N}:{p.Id:N}", ct);
            }

            await db.SaveChangesAsync(ct);
            await publisher.FlushPushAsync(ct);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Referral notification failed");
        }
    }
}
