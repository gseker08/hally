using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Families;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Users;
using Hally.Infrastructure.Analytics;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.ModelBinding;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Hally.Api.Features.Invitations;

/// <param name="Role">"parent" (default), "caregiver", or "relative" (a relative: a caregiver with a <c>Kinship</c>).</param>
/// <param name="AccessUntil">Caregivers: when access ends (null = until removed).</param>
/// <param name="ChildIds">Caregivers: the children they look after (empty or null = all).</param>
/// <param name="CanSeeHealth">Caregivers: may read the health card. Off by default.</param>
/// <param name="Kinship">"relative" only: PaternalGrandmother, MaternalGrandmother, Grandfather, MaternalAunt, PaternalAunt,
/// PaternalUncle, MaternalUncle or Other (the default).</param>
/// <param name="CanPropose">Caregivers: may suggest adding or changing records (each waits for a parent). On by default.</param>
/// <param name="CanProposeDelete">Caregivers: may suggest deleting records. Off by default.</param>
public record CreateInvitationRequest(string? Role = null, DateTimeOffset? AccessUntil = null, IReadOnlyList<Guid>? ChildIds = null, bool CanSeeHealth = false,
    string? Kinship = null, bool CanPropose = true, bool CanProposeDelete = false);
/// <param name="Role">"parent" or "caregiver": what the invited person becomes.</param>
public record InvitationCreatedDto(Guid Id, string Token, string Url, string ShareText, string WhatsAppUrl, DateTimeOffset ExpiresAt, string Role = "parent");
/// <param name="Kinship">For a relative's invitation, how they are related (see <see cref="CreateInvitationRequest"/>).</param>
/// <param name="PhotoUrl">The family photo while the invitation is pending (<c>/api/v1/invitations/{token}/photo</c>), or null.</param>
public record InvitationPreviewDto(string FamilyName, string InvitedBy, string Status, DateTimeOffset ExpiresAt, string Role = "parent", string? Kinship = null,
    string? PhotoUrl = null);
public record InvitationAcceptedDto(Guid FamilyId, string FamilyName);

[ApiController]
[Authorize]
public class InvitationsController(
    HallyDbContext db,
    IAnalytics analytics,
    IOptions<AppOptions> app,
    Billing.EntitlementService entitlements,
    TimeProvider clock) : ControllerBase
{
    /// <summary>Creates a 7-day invitation link for another parent or a caregiver, with a prefilled WhatsApp message.
    /// Only parents can invite.</summary>
    [HttpPost("api/v1/families/{familyId:guid}/invitations")]
    [Idempotent]
    [Authorize(Policy = Policies.FamilyMember)]
    [ProducesResponseType<InvitationCreatedDto>(201)]
    public async Task<IActionResult> Create(Guid familyId, [FromBody(EmptyBodyBehavior = EmptyBodyBehavior.Allow)] CreateInvitationRequest? request,
        CancellationToken ct)
    {
        var role = ParseRole(request?.Role);
        var relative = request?.Role?.Trim().Equals("relative", StringComparison.OrdinalIgnoreCase) == true;
        var kinship = relative ? KinshipNames.Parse(request?.Kinship) ?? Kinship.Other : (Kinship?)null;
        if (role == FamilyRole.Caregiver)
        {
            var caregivers = await db.FamilyMembers.CountAsync(m => m.FamilyId == familyId && m.Role == FamilyRole.Caregiver, ct);
            if (caregivers >= Family.MaxCaregivers)
            {
                throw new DomainException("family.caregiver_limit", $"A family can have at most {Family.MaxCaregivers} caregivers.");
            }
        }
        else
        {
            await entitlements.EnsureCanAddAdultAsync(familyId, ct);
        }

        var userId = User.UserId();
        var inviter = await db.Users.AsNoTracking().FirstAsync(u => u.Id == userId, ct);
        var token = Crypto.NewToken();
        var invitation = new Invitation(familyId, userId, Crypto.Sha256(token), clock.GetUtcNow(), role: role);
        if (role == FamilyRole.Caregiver)
        {
            var family = await db.Families.AsNoTracking().Include(f => f.Children).FirstAsync(f => f.Id == familyId, ct);
            var access = new CaregiverAccess(request?.AccessUntil, request?.ChildIds ?? [], request?.CanSeeHealth ?? false, kinship,
                request?.CanPropose ?? true, request?.CanProposeDelete ?? false);
            access.Validate(family, clock.GetUtcNow());
            invitation.LimitCaregiver(access);
        }

        db.Invitations.Add(invitation);
        analytics.Track(AnalyticsEvents.InvitationCreated, userId, familyId);
        await db.SaveChangesAsync(ct);

        var url = $"{app.Value.PublicBaseUrl.TrimEnd('/')}/i/{token}";
        var text = ShareText(inviter, app.Value.Name, url, role, kinship);
        return StatusCode(201, new InvitationCreatedDto(invitation.Id, token, url, text,
            $"https://wa.me/?text={Uri.EscapeDataString(text)}", invitation.ExpiresAt, RoleName(role)));
    }

    /// <summary>Public preview shown on the invite landing page and in the app before accepting.</summary>
    [HttpGet("api/v1/invitations/{token}")]
    [AllowAnonymous]
    public async Task<ActionResult<InvitationPreviewDto>> Preview(string token, CancellationToken ct)
    {
        var invitation = await Find(token, ct);
        var inviter = await db.Users.AsNoTracking().Where(u => u.Id == invitation.InvitedByUserId)
            .Select(u => u.DisplayName).FirstAsync(ct);
        var status = invitation.StatusAt(clock.GetUtcNow());
        var photo = status == InvitationStatus.Pending && invitation.Family!.PhotoUpdatedAt is { } at
            ? $"/api/v1/invitations/{Uri.EscapeDataString(token)}/photo?v={at.ToUnixTimeMilliseconds()}"
            : null;
        return new InvitationPreviewDto(invitation.Family!.Name, inviter, status.ToString().ToLowerInvariant(), invitation.ExpiresAt,
            RoleName(invitation.Role), invitation.Kinship?.ToString(), photo);
    }

    [HttpPost("api/v1/invitations/{token}/accept")]
    [Idempotent]
    [ProducesResponseType<InvitationAcceptedDto>(200)]
    public async Task<IActionResult> Accept(string token, CancellationToken ct)
    {
        var userId = User.UserId();
        var invitation = await Find(token, ct, track: true);
        var family = await db.Families.Include(f => f.Members).Include(f => f.Children).FirstAsync(f => f.Id == invitation.FamilyId, ct);
        var wasMember = family.IsMember(userId);
        if (!wasMember && invitation.Role != FamilyRole.Caregiver && invitation.StatusAt(clock.GetUtcNow()) == InvitationStatus.Pending)
        {
            // Checked after the invitation itself so an expired or used link still says so.
            await entitlements.EnsureCanAddAdultAsync(family.Id, ct);
        }

        invitation.Accept(family, userId, clock.GetUtcNow());
        if (!wasMember)
        {
            // A former caregiver who comes back leaves "Eski bakıcılar".
            await db.FormerCaregivers.Where(f => f.FamilyId == family.Id && f.UserId == userId).ExecuteDeleteAsync(ct);
            analytics.Track(AnalyticsEvents.InvitationAccepted, userId, family.Id);
        }

        await db.SaveChangesAsync(ct);
        return Ok(new InvitationAcceptedDto(family.Id, family.Name));
    }

    private async Task<Invitation> Find(string token, CancellationToken ct, bool track = false)
    {
        var hash = Crypto.Sha256(token);
        var query = db.Invitations.Include(i => i.Family).AsQueryable();
        if (!track)
        {
            query = query.AsNoTracking();
        }

        return await query.FirstOrDefaultAsync(i => i.TokenHash == hash, ct)
               ?? throw new NotFoundException("invitation.not_found", "Invitation not found.");
    }

    private static FamilyRole ParseRole(string? role) => role?.Trim().ToLowerInvariant() switch
    {
        null or "" or "parent" => FamilyRole.Adult,
        "caregiver" or "relative" => FamilyRole.Caregiver,
        _ => throw new DomainException("invitation.role_invalid", "Role must be 'parent', 'caregiver' or 'relative'."),
    };

    public static string RoleName(FamilyRole role) => role == FamilyRole.Caregiver ? "caregiver" : "parent";

    private static string ShareText(User inviter, string appName, string url, FamilyRole role, Kinship? kinship) =>
        Texts.Get(inviter.Locale, kinship is not null ? "invite.relative" : role == FamilyRole.Caregiver ? "invite.caregiver" : "invite.parent",
            ("name", inviter.DisplayName), ("app", appName), ("url", url));
}
