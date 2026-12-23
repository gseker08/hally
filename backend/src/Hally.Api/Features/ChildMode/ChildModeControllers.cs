using System.Security.Cryptography;
using FluentValidation;
using Hally.Api.Auth;
using Hally.Api.Common;
using Hally.Domain.ChildMode;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;

namespace Hally.Api.Features.ChildMode;

public record PairingCodeDto(string Code, DateTimeOffset ExpiresAt);

public record PairRequest(string Code, string? DeviceName);

/// <param name="Token">Send as the <c>X-Hally-Child</c> header. Shown once; only its hash is stored.</param>
/// <param name="Kind">"Child" opens child mode; "Elder" opens Kolay mod for a relative.</param>
public record PairResultDto(string Token, Guid FamilyId, ChildProfileDto Child, string Kind = "Child");

public record ChildDeviceDto(Guid Id, string? Name, DateTimeOffset PairedAt, DateTimeOffset LastSeenAt, string? Platform = null);

/// <param name="HasExitPin">Read only: whether the parents set the PIN that takes a child's phone out of child mode.</param>
public record ChildModeSettingsDto(bool RequireApproval, bool HasExitPin = false);

/// <param name="Pin">Four digits; null removes it.</param>
/// <param name="CurrentPin">The PIN being replaced or removed; required once a PIN is set, so a child holding a parent's
/// phone cannot quietly set their own and leave child mode with it.</param>
/// <param name="Reset">"PIN'i sıfırla" for a forgotten PIN: the app asks the phone's own lock (Ebeveyn kilidi) first.</param>
public record ExitPinRequest(string? Pin, string? CurrentPin = null, bool Reset = false);

public record ChildExitRequest(string Pin);

/// <param name="Codes">Extra-time codes the device accepted while it was offline.</param>
public record ScreenReportRequest(int UsedSeconds, IReadOnlyList<UsedScreenCode>? Codes = null);

public record MinutesRequest(int Minutes);

public class PairRequestValidator : AbstractValidator<PairRequest>
{
    public PairRequestValidator()
    {
        RuleFor(x => x.Code).NotEmpty().Matches("^[0-9]{6}$");
        RuleFor(x => x.DeviceName).MaximumLength(60);
    }
}

/// <summary>
/// Server-wide brake on guessing pairing codes. The per-address limit alone does not stop someone with many addresses;
/// this one counts wrong codes from everyone. While it is exhausted, pairing answers 429 for the rest of the window.
/// </summary>
public sealed class PairGuard(int failuresPer10Minutes)
{
    private readonly System.Threading.RateLimiting.FixedWindowRateLimiter _failures = new(new System.Threading.RateLimiting.FixedWindowRateLimiterOptions
    {
        PermitLimit = Math.Max(1, failuresPer10Minutes),
        Window = TimeSpan.FromMinutes(10),
        QueueLimit = 0,
    });

    /// <summary>True while the window's wrong codes are used up.</summary>
    public bool Blocked
    {
        get
        {
            using var lease = _failures.AttemptAcquire(0);
            return !lease.IsAcquired;
        }
    }

    public void Failed() => _failures.AttemptAcquire(1).Dispose();

    /// <summary>The rate limit partition for an address: IPv4 as is, IPv6 by its /64 network.</summary>
    public static string ClientKey(System.Net.IPAddress? address)
    {
        if (address is null)
        {
            return "unknown";
        }

        if (address.IsIPv4MappedToIPv6)
        {
            address = address.MapToIPv4();
        }

        if (address.AddressFamily != System.Net.Sockets.AddressFamily.InterNetworkV6)
        {
            return address.ToString();
        }

        var bytes = address.GetAddressBytes();
        return Convert.ToHexString(bytes, 0, 8) + "::/64";
    }
}

/// <summary>429 <c>pairing.busy</c>: too many wrong codes on the server just now; try again in a few minutes.</summary>
public class PairingBusyException() : DomainException("pairing.busy", "Too many tries right now. Try again in a few minutes.");

/// <summary>422 <c>child.exit_pin_wrong</c>; the answer carries <c>triesLeft</c>.</summary>
public class ExitPinWrongException(int triesLeft) : DomainException("child.exit_pin_wrong", "Wrong PIN.")
{
    public int TriesLeft { get; } = triesLeft;
}

public class ExitPinRequestValidator : AbstractValidator<ExitPinRequest>
{
    public ExitPinRequestValidator()
    {
        RuleFor(x => x.Pin).Matches("^[0-9]{4}$").When(x => x.Pin is not null);
        RuleFor(x => x.CurrentPin).Matches("^[0-9]{4}$").When(x => x.CurrentPin is not null);
    }
}

public class ChildExitRequestValidator : AbstractValidator<ChildExitRequest>
{
    public ChildExitRequestValidator() => RuleFor(x => x.Pin).NotEmpty().Matches("^[0-9]{4}$");
}

public class ScreenReportRequestValidator : AbstractValidator<ScreenReportRequest>
{
    public ScreenReportRequestValidator()
    {
        RuleFor(x => x.UsedSeconds).InclusiveBetween(0, 24 * 3600);
        RuleFor(x => x.Codes!.Count).LessThanOrEqualTo(20).When(x => x.Codes is not null);
        RuleForEach(x => x.Codes).ChildRules(c =>
        {
            c.RuleFor(x => x.Code).NotEmpty().Matches("^[0-9]{6}$");
            c.RuleFor(x => x.UsedSeconds).InclusiveBetween(0, 24 * 3600);
        });
    }
}

public class MinutesRequestValidator : AbstractValidator<MinutesRequest>
{
    public MinutesRequestValidator() => RuleFor(x => x.Minutes).InclusiveBetween(5, ScreenBonus.MaxMinutes);
}

/// <summary>Parent side of child mode: pairing codes, paired phones, approvals and extra screen minutes. Parents only.</summary>
[ApiController]
[Authorize(Policy = Policies.FamilyMember)]
[Route("api/v1/families/{familyId:guid}")]
public class ChildModeController(HallyDbContext db, ChildModeService childMode, ChildAppService apps, TimeProvider clock) : ControllerBase
{
    /// <summary>A six-digit code to type on the child's phone, valid for ten minutes and once. A new code replaces the
    /// child's previous unused one.</summary>
    [HttpPost("children/{childId:guid}/pairing-code")]
    public async Task<PairingCodeDto> CreateCode(Guid familyId, Guid childId, CancellationToken ct)
    {
        // A relative's phone pairs the same way but opens Kolay mod (no lock, no filters): the app reads Kind.
        await EnsureChild(familyId, childId, ct);

        var now = clock.GetUtcNow();
        await db.PairingCodes.Where(c => c.ChildId == childId && c.UsedAt == null).ExecuteDeleteAsync(ct);
        string code;
        string hash;
        do
        {
            code = RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6");
            hash = Crypto.Sha256(code);
        }
        while (await db.PairingCodes.AnyAsync(c => c.CodeHash == hash && c.UsedAt == null && c.ExpiresAt > now, ct));

        var pairing = new PairingCode(familyId, childId, User.UserId(), hash, now);
        db.PairingCodes.Add(pairing);
        await db.SaveChangesAsync(ct);
        return new PairingCodeDto(code, pairing.ExpiresAt);
    }

    [HttpGet("children/{childId:guid}/devices")]
    public async Task<IReadOnlyList<ChildDeviceDto>> Devices(Guid familyId, Guid childId, CancellationToken ct)
    {
        await EnsureChild(familyId, childId, ct);
        return await db.ChildDevices.AsNoTracking().Where(d => d.ChildId == childId && d.RevokedAt == null).OrderBy(d => d.CreatedAt)
            .Select(d => new ChildDeviceDto(d.Id, d.Name, d.CreatedAt, d.LastSeenAt, d.Platform)).ToListAsync(ct);
    }

    /// <summary>Unpairs a phone: it stops working at its next request and goes back to the pairing screen.</summary>
    [HttpDelete("children/{childId:guid}/devices/{deviceId:guid}")]
    public async Task<IActionResult> Unpair(Guid familyId, Guid childId, Guid deviceId, CancellationToken ct)
    {
        var device = await db.ChildDevices.FirstOrDefaultAsync(d => d.Id == deviceId && d.ChildId == childId && d.FamilyId == familyId, ct)
                     ?? throw new NotFoundException("device.not_found", "Device not found.");
        device.Revoke(clock.GetUtcNow());
        await db.SaveChangesAsync(ct);
        await apps.ForgetDeviceAsync(childId, deviceId, ct);
        return NoContent();
    }

    [HttpGet("child-mode")]
    public async Task<ChildModeSettingsDto> Settings(Guid familyId, CancellationToken ct) =>
        await db.Families.AsNoTracking().Where(f => f.Id == familyId)
            .Select(f => new ChildModeSettingsDto(f.RequireChildApproval, f.ChildExitPinHash != null)).FirstAsync(ct);

    [HttpPut("child-mode")]
    public async Task<ChildModeSettingsDto> UpdateSettings(Guid familyId, ChildModeSettingsDto request, CancellationToken ct)
    {
        var family = await db.Families.FirstAsync(f => f.Id == familyId, ct);
        family.SetChildApproval(request.RequireApproval);
        await db.SaveChangesAsync(ct);
        return new ChildModeSettingsDto(family.RequireChildApproval, family.ChildExitPinHash is not null);
    }

    /// <summary>Sets (or with a null PIN removes) the parents' PIN that takes a child's phone out of child mode. It
    /// counts for every child phone in the family. Only a salted hash is stored. Changing a set PIN needs the current
    /// one (422 <c>child.exit_pin_current_wrong</c>) unless <c>reset</c> is true.</summary>
    [HttpPut("child-mode/exit-pin")]
    public async Task<ChildModeSettingsDto> SetExitPin(Guid familyId, ExitPinRequest request, CancellationToken ct)
    {
        var family = await db.Families.FirstAsync(f => f.Id == familyId, ct);
        if (family.ChildExitPinHash is { } current && !request.Reset && (request.CurrentPin is null || !Crypto.VerifyPin(request.CurrentPin, current)))
        {
            throw new DomainException("child.exit_pin_current_wrong", "Type the current PIN first.");
        }

        family.SetChildExitPin(request.Pin is null ? null : Crypto.HashPin(request.Pin));
        await db.SaveChangesAsync(ct);
        return new ChildModeSettingsDto(family.RequireChildApproval, family.ChildExitPinHash is not null);
    }

    /// <summary>What the children marked done and waits for a parent, oldest first.</summary>
    [HttpGet("claims")]
    public Task<IReadOnlyList<ClaimDto>> Claims(Guid familyId, CancellationToken ct) => childMode.PendingAsync(familyId, ct);

    [HttpPost("claims/{claimId:guid}/approve")]
    public async Task<IReadOnlyList<ClaimDto>> Approve(Guid familyId, Guid claimId, CancellationToken ct)
    {
        await childMode.DecideAsync(familyId, claimId, true, User.UserId(), ct);
        return await childMode.PendingAsync(familyId, ct);
    }

    [HttpPost("claims/{claimId:guid}/reject")]
    public async Task<IReadOnlyList<ClaimDto>> Reject(Guid familyId, Guid claimId, CancellationToken ct)
    {
        await childMode.DecideAsync(familyId, claimId, false, User.UserId(), ct);
        return await childMode.PendingAsync(familyId, ct);
    }

    /// <summary>Today's screen time as the child's phone measured it.</summary>
    [CaregiverAllowed]
    [HttpGet("children/{childId:guid}/device-screen")]
    public Task<ChildScreenDto> Screen(Guid familyId, Guid childId, CancellationToken ct) => childMode.ScreenAsync(familyId, childId, ct);

    /// <summary>Extra minutes for today; a locked phone opens again at its next check.</summary>
    [HttpPost("children/{childId:guid}/screen-bonus")]
    public Task<ChildScreenDto> Grant(Guid familyId, Guid childId, MinutesRequest request, CancellationToken ct) =>
        childMode.GrantAsync(familyId, childId, request.Minutes, User.UserId(), ct);

    /// <summary>A one-time code for the child's device while it has no internet; it gives time only once it is typed there.</summary>
    [HttpPost("children/{childId:guid}/screen-code")]
    public Task<ScreenCodeDto> ScreenCode(Guid familyId, Guid childId, MinutesRequest request, [FromServices] ScreenCodes codes, CancellationToken ct) =>
        codes.IssueAsync(familyId, childId, request.Minutes, User.UserId(), ct);

    private async Task EnsureChild(Guid familyId, Guid childId, CancellationToken ct)
    {
        if (!await db.Children.AnyAsync(c => c.FamilyId == familyId && c.Id == childId, ct))
        {
            throw new NotFoundException("child.not_found", "Child not found.");
        }
    }
}

/// <summary>
/// What a paired child phone calls (header <c>X-Hally-Child</c>). The child is fixed by the device, so no route takes a
/// family or child id: a child phone can never reach another child or any parent endpoint. A relative's Kolay mod phone
/// pairs the same way but may only use pairing and exit here (<see cref="ChildDeviceAuth.ChildOnlyPolicy"/>).
/// </summary>
[ApiController]
[Authorize(Policy = ChildDeviceAuth.Policy)]
[Route("api/v1/child")]
public class ChildController(HallyDbContext db, ChildModeService childMode, Asks.AskService asks, ChildAppService apps, PairGuard guard, TimeProvider clock) : ControllerBase
{
    public const string PairRateLimit = "child-pair";

    /// <summary>Pairs this phone with the code from a parent's phone. Wrong codes are rate limited per address.</summary>
    [AllowAnonymous]
    [EnableRateLimiting(PairRateLimit)]
    [HttpPost("pair")]
    public async Task<PairResultDto> Pair(PairRequest request, CancellationToken ct)
    {
        if (guard.Blocked)
        {
            throw new PairingBusyException();
        }

        var now = clock.GetUtcNow();
        var hash = Crypto.Sha256(request.Code);
        var code = await db.PairingCodes.FirstOrDefaultAsync(c => c.CodeHash == hash && c.UsedAt == null && c.ExpiresAt > now, ct);
        if (code is null)
        {
            guard.Failed();
            throw new DomainException("pairing.code_invalid", "This code is wrong or expired. Ask for a new one.");
        }

        var child = await db.Children.AsNoTracking().FirstAsync(c => c.Id == code.ChildId, ct);
        code.Use(now);
        var token = Crypto.NewToken();
        db.ChildDevices.Add(new ChildDevice(code.FamilyId, code.ChildId, Crypto.Sha256(token), request.DeviceName, now));
        await db.SaveChangesAsync(ct);
        return new PairResultDto(token, code.FamilyId, new ChildProfileDto(child.Id, child.FirstName, child.Color, child.PhotoKey is not null),
            child.Kind.ToString());
    }

    /// <summary>
    /// "Ebeveyn çıkışı": a parent types the family's exit PIN on the child's phone, and the phone leaves child mode (it is
    /// unpaired as if a parent had removed it). 422 <c>child.exit_no_pin</c> when no PIN is set,
    /// <c>child.exit_pin_wrong</c> (with <c>triesLeft</c>), or <c>child.exit_blocked</c> after five wrong tries in a row
    /// (15 minutes).
    /// </summary>
    [HttpPost("exit")]
    public async Task<IActionResult> Exit(ChildExitRequest request, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var device = await db.ChildDevices.FirstAsync(d => d.Id == User.ChildDeviceId(), ct);
        if (device.ExitBlocked(now))
        {
            throw new DomainException("child.exit_blocked", "Too many wrong PINs. Try again in 15 minutes.");
        }

        var pinHash = await db.Families.AsNoTracking().Where(f => f.Id == device.FamilyId).Select(f => f.ChildExitPinHash).FirstAsync(ct)
                      ?? throw new DomainException("child.exit_no_pin", "No exit PIN is set. A parent can unpair this phone from their own phone.");
        if (!Crypto.VerifyPin(request.Pin, pinHash))
        {
            var left = device.ExitFailed(now);
            await db.SaveChangesAsync(ct);
            if (left == 0)
            {
                throw new DomainException("child.exit_blocked", "Too many wrong PINs. Try again in 15 minutes.");
            }

            throw new ExitPinWrongException(left);
        }

        device.Revoke(now);
        await db.SaveChangesAsync(ct);
        await apps.ForgetDeviceAsync(device.ChildId, device.Id, ct);
        await childMode.DeviceExitedAsync(device, ct);
        return NoContent();
    }

    [Authorize(Policy = ChildDeviceAuth.ChildOnlyPolicy)]
    [HttpGet("home")]
    public Task<ChildHomeDto> Home(CancellationToken ct) => childMode.HomeAsync(User.ChildFamilyId(), User.ChildId(), ct);

    [Authorize(Policy = ChildDeviceAuth.ChildOnlyPolicy)]
    [HttpPost("chores/{choreId:guid}/done")]
    public async Task<ChildHomeDto> ChoreDone(Guid choreId, CancellationToken ct)
    {
        await childMode.MarkDoneAsync(User.ChildFamilyId(), User.ChildId(), ClaimKind.Chore, choreId, ct);
        return await Home(ct);
    }

    [Authorize(Policy = ChildDeviceAuth.ChildOnlyPolicy)]
    [HttpPost("habits/{habitId:guid}/done")]
    public async Task<ChildHomeDto> HabitDone(Guid habitId, CancellationToken ct)
    {
        await childMode.MarkDoneAsync(User.ChildFamilyId(), User.ChildId(), ClaimKind.Habit, habitId, ct);
        return await Home(ct);
    }

    /// <summary>Spends cherries; 422 <c>points.not_enough</c> when the jar is short.</summary>
    [Authorize(Policy = ChildDeviceAuth.ChildOnlyPolicy)]
    [HttpPost("rewards/{rewardId:guid}/redeem")]
    public async Task<ChildHomeDto> Redeem(Guid rewardId, CancellationToken ct)
    {
        await childMode.RedeemAsync(User.ChildFamilyId(), User.ChildId(), rewardId, ct);
        return await Home(ct);
    }

    /// <summary>The phone's measured screen time today (its running total); the answer says whether to lock.</summary>
    [Authorize(Policy = ChildDeviceAuth.ChildOnlyPolicy)]
    [HttpPost("screen")]
    public Task<ChildScreenDto> Report(ScreenReportRequest request, CancellationToken ct) =>
        childMode.ReportUsageAsync(User.ChildFamilyId(), User.ChildId(), request.UsedSeconds, request.Codes ?? [], ct);

    [Authorize(Policy = ChildDeviceAuth.ChildOnlyPolicy)]
    [HttpGet("screen")]
    public Task<ChildScreenDto> Screen(CancellationToken ct) => childMode.ScreenAsync(User.ChildFamilyId(), User.ChildId(), ct);

    /// <summary>"Biraz daha süre isteyebilir miyim?": a request the parents answer with Evet/Hayır; a yes adds the
    /// minutes. Asking again while it waits does nothing.</summary>
    [Authorize(Policy = ChildDeviceAuth.ChildOnlyPolicy)]
    [HttpPost("screen/request")]
    public async Task<IActionResult> RequestTime(MinutesRequest request, CancellationToken ct)
    {
        await asks.TimeAsync(User.ChildFamilyId(), User.ChildId(), request.Minutes, ct);
        return NoContent();
    }
}
