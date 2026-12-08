using Hally.Domain.Common;

namespace Hally.Domain.Health;

/// <summary>What was measured. Units are fixed: mmHg, mg/dL, kg, °C, %.</summary>
public enum MeasurementKind
{
    BloodPressure,
    Glucose,
    Weight,
    Temperature,
    Oxygen,
}

/// <summary>A blood sugar reading's moment: "aç" or "tok".</summary>
public enum GlucoseTiming
{
    Fasting,
    AfterMeal,
}

/// <summary>
/// One reading the family wrote down ("Bugün 08:40 · 128/82 · nabız 72"). Hally only keeps it and compares it with the
/// range the family entered from their doctor; it never proposes a range or says what a value means.
/// </summary>
public class Measurement : Entity
{
    private Measurement() { }

    public Measurement(Guid familyId, Guid childId, MeasurementKind kind, decimal value, decimal? value2, int? pulse, GlucoseTiming? timing,
        DateTimeOffset measuredAt, Guid? recordedByUserId, string? note, MeasurementRange? range, DateTimeOffset now)
    {
        if (kind == MeasurementKind.BloodPressure)
        {
            value = Math.Round(ToMmHg(value), 0, MidpointRounding.AwayFromZero);
            value2 = value2 is { } v2 ? Math.Round(ToMmHg(v2), 0, MidpointRounding.AwayFromZero) : null;
        }

        var (min, max) = Bounds(kind);
        if (value < min || value > max)
        {
            throw new DomainException("measurement.value_invalid", $"Value must be {min}-{max}.");
        }

        if (kind == MeasurementKind.BloodPressure)
        {
            if (value2 is not { } dia || dia < 30 || dia > 200 || dia >= value)
            {
                throw new DomainException("measurement.value_invalid", "Diastolic must be 30-200 and below systolic.");
            }
        }
        else
        {
            value2 = null;
        }

        if (pulse is < 20 or > 250)
        {
            throw new DomainException("measurement.value_invalid", "Pulse must be 20-250.");
        }

        if (measuredAt > now.AddMinutes(5))
        {
            throw new DomainException("measurement.in_future", "A reading cannot be in the future.");
        }

        if (note is { Length: > 200 })
        {
            throw new DomainException("measurement.text_too_long", "A note is at most 200 characters.");
        }

        FamilyId = familyId;
        ChildId = childId;
        Kind = kind;
        Value = value;
        Value2 = value2;
        Pulse = kind is MeasurementKind.BloodPressure or MeasurementKind.Oxygen ? pulse : null;
        Timing = kind == MeasurementKind.Glucose ? timing : null;
        MeasuredAt = measuredAt.ToUniversalTime();
        RecordedByUserId = recordedByUserId;
        Note = string.IsNullOrWhiteSpace(note) ? null : note.Trim();
        OutOfRange = range?.IsOutside(value, value2) ?? false;
        CreatedAt = now;
    }

    /// <summary>
    /// In Turkey blood pressure is said and written in cmHg: "12'ye 8" is 120/80 mmHg, "12,5'e 8" is 125/80. No device
    /// shows a value under 30 mmHg, so anything below 30 is that short form and is multiplied by ten. The app does the same.
    /// </summary>
    public static decimal ToMmHg(decimal v) => v < 30 ? v * 10 : v;

    /// <summary>What a person can physically read on a device; anything outside is a typo, not a reading.</summary>
    public static (decimal Min, decimal Max) Bounds(MeasurementKind kind) => kind switch
    {
        MeasurementKind.BloodPressure => (50, 300),
        MeasurementKind.Glucose => (10, 1000),
        MeasurementKind.Weight => (1, 400),
        MeasurementKind.Temperature => (30, 45),
        _ => (50, 100),
    };

    public Guid FamilyId { get; private set; }

    /// <summary>The person (a child or a relative).</summary>
    public Guid ChildId { get; private set; }
    public MeasurementKind Kind { get; private set; }

    /// <summary>Systolic for blood pressure, else the value itself.</summary>
    public decimal Value { get; private set; }

    /// <summary>Diastolic for blood pressure.</summary>
    public decimal? Value2 { get; private set; }
    public int? Pulse { get; private set; }
    public GlucoseTiming? Timing { get; private set; }
    public DateTimeOffset MeasuredAt { get; private set; }
    public Guid? RecordedByUserId { get; private set; }
    public string? Note { get; private set; }

    /// <summary>Outside the family's range when it was written (an orange mark and a notification, never red).</summary>
    public bool OutOfRange { get; private set; }
}

/// <summary>"Doktorun aralığı": the limits the family entered for one person and one kind. Both ends optional.</summary>
public class MeasurementRange : Entity
{
    private MeasurementRange() { }

    public MeasurementRange(Guid familyId, Guid childId, MeasurementKind kind)
    {
        FamilyId = familyId;
        ChildId = childId;
        Kind = kind;
    }

    public Guid FamilyId { get; private set; }
    public Guid ChildId { get; private set; }
    public MeasurementKind Kind { get; private set; }
    public decimal? Min { get; private set; }
    public decimal? Max { get; private set; }

    /// <summary>Diastolic limits for blood pressure.</summary>
    public decimal? Min2 { get; private set; }
    public decimal? Max2 { get; private set; }

    public void Set(decimal? min, decimal? max, decimal? min2, decimal? max2)
    {
        if (Kind == MeasurementKind.BloodPressure)
        {
            // "12-14" from the doctor means 120-140 mmHg, as with readings.
            min = min is { } a ? Measurement.ToMmHg(a) : null;
            max = max is { } b ? Measurement.ToMmHg(b) : null;
            min2 = min2 is { } c ? Measurement.ToMmHg(c) : null;
            max2 = max2 is { } d ? Measurement.ToMmHg(d) : null;
        }

        if (min > max || min2 > max2)
        {
            throw new DomainException("measurement.range_invalid", "The lower limit must not be above the upper one.");
        }

        if (min is null && max is null && min2 is null && max2 is null)
        {
            throw new DomainException("measurement.range_invalid", "Enter at least one limit.");
        }

        Min = min;
        Max = max;
        Min2 = Kind == MeasurementKind.BloodPressure ? min2 : null;
        Max2 = Kind == MeasurementKind.BloodPressure ? max2 : null;
    }

    public bool IsOutside(decimal value, decimal? value2) =>
        value < Min || value > Max || (value2 is { } v2 && (v2 < Min2 || v2 > Max2));
}
