using System.Text.RegularExpressions;
using Hally.Domain.Common;

namespace Hally.Domain.ChildMode;

/// <summary>
/// A site a parent blocked, or allowed for "only the sites I allow", on a child's devices. The device's site filter
/// matches the domain and every subdomain (youtube.com also covers m.youtube.com).
/// </summary>
public partial class ChildSite : Entity
{
    public const int MaxDomainLength = 253;
    public const int MaxPerChild = 300;

    private ChildSite() { }

    public ChildSite(Guid familyId, Guid childId, string domain, bool allowed, DateTimeOffset now)
    {
        FamilyId = familyId;
        ChildId = childId;
        Domain = Normalize(domain) ?? throw new DomainException("site.domain_invalid", "Enter a site like youtube.com.");
        Allowed = allowed;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public string Domain { get; private set; } = default!;

    /// <summary>True: on the allow list; false: blocked.</summary>
    public bool Allowed { get; private set; }

    public void Set(bool allowed) => Allowed = allowed;

    /// <summary>"https://www.YouTube.com/watch?v=1" → "youtube.com"; null when it isn't a domain.</summary>
    public static string? Normalize(string? input)
    {
        var s = input?.Trim().ToLowerInvariant() ?? "";
        var scheme = s.IndexOf("://", StringComparison.Ordinal);
        if (scheme >= 0)
        {
            s = s[(scheme + 3)..];
        }

        var end = s.IndexOfAny(['/', '?', '#', ':']);
        if (end >= 0)
        {
            s = s[..end];
        }

        s = s.TrimEnd('.');
        if (s.StartsWith("www.", StringComparison.Ordinal))
        {
            s = s[4..];
        }

        try
        {
            // "çiçek.com" → "xn--iek-qla.com": DNS only knows the ASCII form.
            s = new System.Globalization.IdnMapping().GetAscii(s);
        }
        catch (ArgumentException)
        {
            return null;
        }

        return s.Length <= MaxDomainLength && DomainPattern().IsMatch(s) ? s : null;
    }

    [GeneratedRegex(@"^(?=.{1,253}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:[a-z]{2,63}|xn--[a-z0-9-]{1,59})$")]
    private static partial Regex DomainPattern();
}
