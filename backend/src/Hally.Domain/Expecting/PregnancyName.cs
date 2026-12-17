using System.Globalization;
using System.Text.RegularExpressions;
using Hally.Domain.Common;

namespace Hally.Domain.Expecting;

/// <summary>Shared rules for a baby name typed or picked in "İsim bulalım".</summary>
public static partial class BabyName
{
    public const int MaxLength = 30;

    private static readonly CultureInfo Turkish = CultureInfo.GetCultureInfo("tr-TR");

    /// <summary>"  defne  nur " → "Defne Nur". Letters (any alphabet), spaces, apostrophes and hyphens only.</summary>
    public static string Clean(string? name)
    {
        var n = Spaces().Replace(name?.Trim() ?? "", " ");
        if (n.Length < 2 || n.Length > MaxLength || !Allowed().IsMatch(n))
        {
            throw new DomainException("pregnancy.name_invalid", "Check the name.");
        }

        return string.Join(' ', n.Split(' ').Select(w => w.Length == 0 ? w : char.ToUpper(w[0], Turkish) + w[1..]));
    }

    /// <summary>What two spellings of the same name share: "defne" and "Defne" are one name.</summary>
    public static string Key(string name) => Spaces().Replace(name.Trim(), " ").ToLower(Turkish);

    [GeneratedRegex(@"\s+")]
    private static partial Regex Spaces();

    [GeneratedRegex(@"^[\p{L}\p{M}][\p{L}\p{M} '’-]*$")]
    private static partial Regex Allowed();
}

/// <summary>
/// One person's swipe on one name for one baby ("İsim bulalım"). Private: nobody sees another person's likes or passes;
/// the family only sees the names everyone who votes liked (matches). A pass is never shown again to that person.
/// </summary>
public class PregnancyNameVote : Entity
{
    private PregnancyNameVote() { }

    public PregnancyNameVote(Guid familyId, Guid pregnancyId, Guid userId, int baby, string name, bool liked, DateTimeOffset now)
    {
        FamilyId = familyId;
        PregnancyId = pregnancyId;
        UserId = userId;
        Baby = baby;
        Name = BabyName.Clean(name);
        Key = BabyName.Key(Name);
        Liked = liked;
        At = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid PregnancyId { get; private set; }
    public Guid UserId { get; private set; }

    /// <summary>Which baby (0-based; twins choose a name for each).</summary>
    public int Baby { get; private set; }
    public string Name { get; private set; } = "";
    public string Key { get; private set; } = "";
    public bool Liked { get; private set; }
    public DateTimeOffset At { get; private set; }

    public void Change(bool liked, DateTimeOffset now)
    {
        Liked = liked;
        At = now;
    }
}

/// <summary>A name someone added themselves ("Kendi ismimizi ekle"): it joins everyone's cards for that baby. Adding is
/// not liking; who added it is shown only to themselves.</summary>
public class PregnancyNameAdded : Entity
{
    private PregnancyNameAdded() { }

    public PregnancyNameAdded(Guid familyId, Guid pregnancyId, int baby, string name, Guid addedBy, DateTimeOffset now)
    {
        FamilyId = familyId;
        PregnancyId = pregnancyId;
        Baby = baby;
        Name = BabyName.Clean(name);
        Key = BabyName.Key(Name);
        AddedByUserId = addedBy;
        At = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid PregnancyId { get; private set; }
    public int Baby { get; private set; }
    public string Name { get; private set; } = "";
    public string Key { get; private set; } = "";
    public Guid AddedByUserId { get; private set; }
    public DateTimeOffset At { get; private set; }
}
