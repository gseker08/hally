using Hally.Domain.Common;
using Hally.Domain.Families;

namespace Hally.Api.Features.Families;

public static class KinshipNames
{
    /// <summary>Null or empty gives null; "None" also gives null (a hired caregiver). Unknown names are a 422.</summary>
    public static Kinship? Parse(string? value)
    {
        if (string.IsNullOrWhiteSpace(value) || value.Trim().Equals("none", StringComparison.OrdinalIgnoreCase))
        {
            return null;
        }

        return Enum.TryParse<Kinship>(value.Trim(), true, out var k) && Enum.IsDefined(k) && !int.TryParse(value, out _)
            ? k
            : throw new DomainException("caregiver.kinship_invalid", "Unknown kinship.");
    }
}
