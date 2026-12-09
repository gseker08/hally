using Hally.Domain.Common;

namespace Hally.Domain.Capture;

public enum CaptureSource
{
    Camera,
    Gallery,
    Screenshot,
    Share,
    Text,
    Clipboard,

    /// <summary>WhatsApp chat import, removed. Kept so captures stored before the removal still load; new captures can't use it.</summary>
    ChatExport,

    /// <summary>Spoken in the "Yakala" studio: the phone's speech recognition turned it into text.</summary>
    Voice,
}

/// <summary>One stored original (photo, screenshot or PDF page set) of a capture.</summary>
public record CaptureFile(string StorageKey, string ContentType);

public enum CaptureStatus
{
    Pending,
    Extracted,
    Failed,
}

/// <summary>Something the user captured (photo, screenshot, shared text). The original file is stored
/// encrypted outside the database; only a storage key is kept here.</summary>
public class Capture : Entity
{
    private Capture() { }

    public Capture(Guid familyId, Guid createdByUserId, CaptureSource source, string? text, string? storageKey, string? contentType, DateTimeOffset now)
    {
        if (string.IsNullOrWhiteSpace(text) && storageKey is null)
        {
            throw new DomainException("capture.empty", "A capture needs text or a file.");
        }

        FamilyId = familyId;
        CreatedByUserId = createdByUserId;
        Source = source;
        Text = string.IsNullOrWhiteSpace(text) ? null : text.Trim();
        StorageKey = storageKey;
        ContentType = contentType;
        CreatedAt = now;
    }

    public Guid FamilyId { get; private set; }
    public Guid CreatedByUserId { get; private set; }
    public CaptureSource Source { get; private set; }
    public string? Text { get; private set; }
    public string? StorageKey { get; private set; }
    public string? ContentType { get; private set; }
    public CaptureStatus Status { get; private set; } = CaptureStatus.Pending;
    public string? FailureCode { get; private set; }
    public string? Summary { get; private set; }

    /// <summary>Further originals after the first one, as "key|contentType" lines (a share can hold several files).</summary>
    public string? ExtraFiles { get; private set; }

    public const int MaxFiles = 6;

    /// <summary>Every stored original, the first one included.</summary>
    public IReadOnlyList<CaptureFile> Files
    {
        get
        {
            var files = new List<CaptureFile>();
            if (StorageKey is not null)
            {
                files.Add(new CaptureFile(StorageKey, ContentType ?? "image/jpeg"));
            }

            foreach (var line in (ExtraFiles ?? string.Empty).Split('\n', StringSplitOptions.RemoveEmptyEntries))
            {
                var parts = line.Split('|', 2);
                files.Add(new CaptureFile(parts[0], parts.Length > 1 ? parts[1] : "image/jpeg"));
            }

            return files;
        }
    }

    public void AddFile(CaptureFile file)
    {
        if (StorageKey is null)
        {
            StorageKey = file.StorageKey;
            ContentType = file.ContentType;
            return;
        }

        if (Files.Count >= MaxFiles)
        {
            throw new DomainException("capture.too_many_files", $"A capture holds at most {MaxFiles} files.");
        }

        ExtraFiles = string.Join('\n', new[] { ExtraFiles, $"{file.StorageKey}|{file.ContentType}" }.Where(x => !string.IsNullOrEmpty(x)));
    }

    public void MarkExtracted(string? summary)
    {
        Status = CaptureStatus.Extracted;
        Summary = summary;
        FailureCode = null;
    }

    public void MarkFailed(string code)
    {
        Status = CaptureStatus.Failed;
        FailureCode = code;
    }

    public void ForgetOriginal()
    {
        StorageKey = null;
        ExtraFiles = null;
    }
}
