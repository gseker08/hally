using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Api.Features.Sharing;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Sharing;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Hally.Api.Features.Health;

public record EmergencyMedicationDto(string Name, string? Dose, List<string> Times);

/// <summary>Everything a hospital or a neighbour needs on one page. Only what the family entered.</summary>
public record EmergencyCardDto(Guid PersonId, string FirstName, string FamilyName, int? Age, string? BloodType, string? Conditions, string? Allergies,
    IReadOnlyList<EmergencyMedicationDto> Medications, string? DoctorName, string? DoctorPhone, string? Notes, IReadOnlyList<EmergencyContactDto> Contacts);

/// <param name="Hours">1-72, default 24.</param>
public record ShareEmergencyCardRequest(int? Hours = null);

/// <summary>"Acil durum kartı": the health card's basics, today's medicines and who to call, plus a short-lived share link
/// (default 24 hours) for a hospital or a neighbour. Free for every family: it is a safety feature.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}/children/{childId:guid}/emergency-card")]
public class EmergencyCardController(HallyDbContext db, EmergencyCardService cards, IOptions<AppOptions> app, TimeProvider clock) : ControllerBase
{
    [CaregiverAllowed(Health = true)]
    [HttpGet]
    public async Task<EmergencyCardDto> Get(Guid familyId, Guid childId, CancellationToken ct) =>
        await cards.BuildAsync(familyId, childId, ct) ?? throw new NotFoundException("child.not_found", "Person not found.");

    [HttpPost("share")]
    [ProducesResponseType<ShareLinkCreatedDto>(201)]
    public async Task<IActionResult> Share(Guid familyId, Guid childId, ShareEmergencyCardRequest request, CancellationToken ct)
    {
        var card = await cards.BuildAsync(familyId, childId, ct) ?? throw new NotFoundException("child.not_found", "Person not found.");
        if (request.Hours is < 1 or > 72)
        {
            throw new DomainException("share_link.lifetime_invalid", "An emergency card link lives 1 to 72 hours.");
        }

        var userId = User.UserId();
        var now = clock.GetUtcNow();
        var token = Crypto.NewToken();
        var link = ShareLink.ForEmergencyCard(familyId, userId, childId, Crypto.Sha256(token), now,
            request.Hours is { } h ? TimeSpan.FromHours(h) : null);
        db.ShareLinks.Add(link);
        await db.SaveChangesAsync(ct);

        var user = await db.Users.AsNoTracking().FirstAsync(u => u.Id == userId, ct);
        var url = $"{app.Value.PublicBaseUrl.TrimEnd('/')}/s/{token}";
        var text = Texts.Get(user.Locale, "emergency.share.text", ("person", card.FirstName), ("url", url));
        return StatusCode(201, new ShareLinkCreatedDto(link.Id, url, text, $"https://wa.me/?text={Uri.EscapeDataString(text)}", link.ExpiresAt));
    }
}

public class EmergencyCardService(HallyDbContext db, TimeProvider clock)
{
    public async Task<EmergencyCardDto?> BuildAsync(Guid familyId, Guid childId, CancellationToken ct)
    {
        var person = await db.Children.AsNoTracking().FirstOrDefaultAsync(c => c.Id == childId && c.FamilyId == familyId, ct);
        if (person is null)
        {
            return null;
        }

        var family = await db.Families.AsNoTracking().Where(f => f.Id == familyId).Select(f => f.Name).FirstAsync(ct);
        var profile = await db.HealthProfiles.AsNoTracking().FirstOrDefaultAsync(p => p.ChildId == childId, ct);
        var meds = await db.Medications.AsNoTracking().Where(m => m.ChildId == childId && m.Active).OrderBy(m => m.CreatedAt).ToListAsync(ct);
        var contacts = await db.EmergencyContacts.AsNoTracking().Where(c => c.ChildId == childId).OrderBy(c => c.Order).ToListAsync(ct);
        var age = person.BirthYear is { } y ? clock.GetUtcNow().Year - y : (int?)null;
        return new EmergencyCardDto(person.Id, person.FirstName, family, age, profile?.BloodType, profile?.Conditions, profile?.Allergies,
            meds.Select(m => new EmergencyMedicationDto(m.Name, m.Dose, m.Times.Select(t => t.ToString("HH:mm")).ToList())).ToList(),
            profile?.DoctorName, profile?.DoctorPhone, profile?.Notes,
            contacts.Select(c => new EmergencyContactDto(c.Name, c.Relation, c.Phone)).ToList());
    }
}
