using System.Security.Cryptography;
using System.Text;
using Hally.Domain.Common;

namespace Hally.Domain.Billing;

public enum OfferKind
{
    /// <summary>The 7-day free trial (in the app or through a store).</summary>
    Trial,

    /// <summary>Typing another family's invite code ("Arkadaş aileni davet et").</summary>
    Referral,
}

/// <summary>
/// One-time offers a sign-in already used. Keeps only a one-way hash of the Google/Apple account id, never the id,
/// email or name, so it survives account deletion: deleting the account and signing in again with the same Google
/// or Apple account does not bring the free trial or an invite gift back (fraud prevention, KVKK md. 5/2-f).
/// </summary>
public class UsedOffer : Entity
{
    private UsedOffer() { }

    public UsedOffer(string identityHash, OfferKind kind, DateTimeOffset now)
    {
        IdentityHash = identityHash;
        Kind = kind;
        CreatedAt = now;
    }

    public string IdentityHash { get; private set; } = default!;
    public OfferKind Kind { get; private set; }

    /// <summary>SHA-256 of the sign-in provider and its account id (hex, 64 characters).</summary>
    public static string Hash(string provider, string subject) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes($"hally-offer:{provider.ToLowerInvariant()}:{subject}"))).ToLowerInvariant();
}
