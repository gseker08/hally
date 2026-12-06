using System.Security.Cryptography;
using Hally.Domain.Common;

namespace Hally.Domain.Billing;

/// <summary>
/// "Arkadaş aileni davet et": a new family typed another family's code. Both got gifted Plus (the inviting family
/// only while under the yearly cap). One row per invited family, so a family can be invited only once.
/// </summary>
public class Referral : Entity
{
    private Referral() { }

    public Referral(Guid referrerFamilyId, Guid referredFamilyId, Guid byUserId, bool referrerRewarded, DateTimeOffset now)
    {
        if (referrerFamilyId == referredFamilyId)
        {
            throw new DomainException("referral.own_family", "A family cannot use its own invite code.");
        }

        ReferrerFamilyId = referrerFamilyId;
        ReferredFamilyId = referredFamilyId;
        ByUserId = byUserId;
        ReferrerRewarded = referrerRewarded;
        CreatedAt = now;
    }

    public Guid ReferrerFamilyId { get; private set; }
    public Guid ReferredFamilyId { get; private set; }

    /// <summary>The parent who typed the code.</summary>
    public Guid ByUserId { get; private set; }

    /// <summary>False when the inviting family had already reached the yearly cap: only the new family got the gift.</summary>
    public bool ReferrerRewarded { get; private set; }

    /// <summary>Unambiguous letters and digits (no 0/O, 1/I/L), so a code read aloud or typed from a screenshot works.</summary>
    public const string CodeAlphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
    public const int CodeLength = 6;

    public static string NewCode()
    {
        Span<char> c = stackalloc char[CodeLength];
        for (var i = 0; i < CodeLength; i++)
        {
            c[i] = CodeAlphabet[RandomNumberGenerator.GetInt32(CodeAlphabet.Length)];
        }

        return new string(c);
    }

    /// <summary>Upper case, without spaces or dashes; null when it cannot be a code.</summary>
    public static string? Normalize(string? code)
    {
        var s = new string((code ?? "").Where(ch => !char.IsWhiteSpace(ch) && ch != '-').ToArray()).ToUpperInvariant();
        return s.Length == CodeLength && s.All(CodeAlphabet.Contains) ? s : null;
    }
}
