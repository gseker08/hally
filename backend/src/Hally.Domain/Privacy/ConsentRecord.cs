using Hally.Domain.Common;

namespace Hally.Domain.Privacy;

public enum ConsentKind
{
    /// <summary>Sending content to the AI service.</summary>
    Ai,

    /// <summary>Keeping a child's or relative's health data.</summary>
    Health,

    /// <summary>A relative sharing their location on the family map, answered on their Kolay mod phone.</summary>
    Location,

    /// <summary>The pregnant person keeping their own pregnancy data ("Bebek bekliyorum").</summary>
    Pregnancy,
}

public enum ConsentAction
{
    Given,
    Withdrawn,

    /// <summary>A relative said "Hayır" on their own phone.</summary>
    Declined,
}

/// <summary>
/// Append-only log of consents (KVKK: the data controller must be able to show who agreed to what, when, and to which
/// text). Never edited; a withdrawal is a new row. AI rows leave with the account; health rows stay with the family
/// (without the person's id once their account is deleted) and go with the child or the family.
/// </summary>
public class ConsentRecord : Entity
{
    private ConsentRecord() { }

    public ConsentRecord(ConsentKind kind, ConsentAction action, Guid? userId, Guid? familyId, Guid? childId, string? mode, string textVersion,
        DateTimeOffset now)
    {
        Kind = kind;
        Action = action;
        UserId = userId;
        FamilyId = familyId;
        ChildId = childId;
        Mode = mode;
        TextVersion = textVersion.Length > 20 ? textVersion[..20] : textVersion;
        CreatedAt = now;
    }

    public ConsentKind Kind { get; private set; }
    public ConsentAction Action { get; private set; }

    /// <summary>Who acted; null when a relative answered on their Easy mode phone, or after the account was deleted.</summary>
    public Guid? UserId { get; private set; }

    public Guid? FamilyId { get; private set; }

    /// <summary>Health: the child or relative it is about.</summary>
    public Guid? ChildId { get; private set; }

    /// <summary>Health: Parent, ElderSelf or ElderAttested.</summary>
    public string? Mode { get; private set; }

    /// <summary>Which version of the consent text was shown ("2026-12-07").</summary>
    public string TextVersion { get; private set; } = default!;
}
