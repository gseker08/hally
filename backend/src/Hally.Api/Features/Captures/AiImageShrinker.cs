using Hally.Infrastructure.Ai;
using Microsoft.Extensions.Options;
using SkiaSharp;

namespace Hally.Api.Features.Captures;

/// <summary>
/// Scales photos down to <see cref="AiOptions.MaxImageSide"/> before they go to the AI service (phones may send up to
/// 2400 px, shared screenshots more). Fewer image tokens and a faster upload; text on a page photo stays readable at
/// 1600 px. Only the copy sent for reading changes: the stored original is untouched. PDFs, small images and anything
/// that cannot be decoded are sent as they are.
/// </summary>
public class AiImageShrinker(IOptions<AiOptions> options, ILogger<AiImageShrinker> logger)
{
    public ImagePart Shrink(ImagePart image)
    {
        var max = options.Value.MaxImageSide;
        if (max <= 0 || image.IsPdf || !image.ContentType.StartsWith("image/", StringComparison.OrdinalIgnoreCase))
        {
            return image;
        }

        try
        {
            using var codec = SKCodec.Create(new SKMemoryStream(image.Content));
            if (codec is null || Math.Max(codec.Info.Width, codec.Info.Height) <= max)
            {
                return image;
            }

            using var decoded = SKBitmap.Decode(codec);
            if (decoded is null)
            {
                return image;
            }

            using var upright = Orient(decoded, codec.EncodedOrigin);
            var scale = (double)max / Math.Max(upright.Width, upright.Height);
            var info = new SKImageInfo(Math.Max(1, (int)Math.Round(upright.Width * scale)), Math.Max(1, (int)Math.Round(upright.Height * scale)));
            using var resized = upright.Resize(info, SKFilterQuality.High);
            if (resized is null)
            {
                return image;
            }

            using var encoded = resized.Encode(SKEncodedImageFormat.Jpeg, 85);
            return encoded is null ? image : new ImagePart(encoded.ToArray(), "image/jpeg");
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Could not scale a photo down; sending it as it is");
            return image;
        }
    }

    /// <summary>Applies the EXIF orientation (a phone photo is often stored sideways with a "rotate" tag); after
    /// re-encoding the tag is gone, so the pixels must be upright.</summary>
    public static SKBitmap Orient(SKBitmap source, SKEncodedOrigin origin)
    {
        if (origin is SKEncodedOrigin.TopLeft)
        {
            return source.Copy();
        }

        var swap = origin is SKEncodedOrigin.LeftTop or SKEncodedOrigin.RightTop or SKEncodedOrigin.RightBottom or SKEncodedOrigin.LeftBottom;
        var result = new SKBitmap(swap ? source.Height : source.Width, swap ? source.Width : source.Height);
        float w = result.Width, h = result.Height;

        // x' = ScaleX*x + SkewX*y + TransX, y' = SkewY*x + ScaleY*y + TransY (source pixel -> upright pixel).
        var m = origin switch
        {
            SKEncodedOrigin.TopRight => new SKMatrix(-1, 0, w, 0, 1, 0, 0, 0, 1),
            SKEncodedOrigin.BottomRight => new SKMatrix(-1, 0, w, 0, -1, h, 0, 0, 1),
            SKEncodedOrigin.BottomLeft => new SKMatrix(1, 0, 0, 0, -1, h, 0, 0, 1),
            SKEncodedOrigin.LeftTop => new SKMatrix(0, 1, 0, 1, 0, 0, 0, 0, 1),
            SKEncodedOrigin.RightTop => new SKMatrix(0, -1, w, 1, 0, 0, 0, 0, 1),
            SKEncodedOrigin.RightBottom => new SKMatrix(0, -1, w, -1, 0, h, 0, 0, 1),
            SKEncodedOrigin.LeftBottom => new SKMatrix(0, 1, 0, -1, 0, h, 0, 0, 1),
            _ => SKMatrix.Identity,
        };
        using var canvas = new SKCanvas(result);
        canvas.SetMatrix(m);
        canvas.DrawBitmap(source, 0, 0);
        return result;
    }
}
