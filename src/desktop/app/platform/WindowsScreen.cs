using System.Text.Json;
using System.Text.RegularExpressions;
#if WINDOWS
using SkiaSharp;
using Tesseract;
#endif

namespace Notchscribe.Desktop;

internal static class WindowsScreen
{
    internal sealed record Observation(double Time, string? Name);
    internal sealed record Scan(List<Observation> Samples, bool Unavailable = false);
    internal sealed record Label(string Text, int X, int Y, int Width, int Height);
    sealed record Match(string Name);
    sealed record Frame(double Time, string File);

    // The local Swift reader uses the same Teams outline and Meet badge
    // detectors as the Mac. Send one bounded frame at a time through stdin.
    internal static async Task<string?> Identify(int width, int height, byte[] rgba, Label[] lines)
    {
        if (lines.Length == 0) return null;
        var header = JsonSerializer.SerializeToUtf8Bytes(new { width, height, lines }, JsonSerializerOptions.Web);
        using var buffer = new MemoryStream(4 + header.Length + rgba.Length);
        buffer.Write(BitConverter.GetBytes(header.Length));
        buffer.Write(header);
        buffer.Write(rgba);
        buffer.Position = 0;
        var match = await DesktopCore.RunAsync<Match>("speaker", buffer);
        return match.Name == "" ? null : match.Name;
    }

#if WINDOWS
    static bool Plain(string path) => (File.GetAttributes(path) & FileAttributes.ReparsePoint) == 0;
    internal static async Task<Scan> Read(string folder)
    {
        var frames = Path.Combine(folder, "frames");
        var index = Path.Combine(folder, "frames.jsonl");
        var metadata = Path.Combine(folder, "meeting.json");
        List<Observation> samples = [];
        try
        {
            if (!Directory.Exists(frames) || !File.Exists(index) ||
                !Plain(folder) || !Plain(frames) || !Plain(index) || !Plain(metadata)) return new(samples);
            using var info = JsonDocument.Parse(File.ReadAllBytes(metadata));
            if (!info.RootElement.TryGetProperty("readSpeakerNames", out var enabled) || !enabled.GetBoolean() ||
                !info.RootElement.GetProperty("voiceLibrary").GetBoolean()) return new(samples);
            using var engine = Open();
            var rows = File.ReadLines(index).Take(43201).ToArray();
            // Bound CPU and process launches even on a twelve-hour recording.
            int count = Math.Min(150, rows.Length);
            for (int i = 0; i < count; i++)
            {
                var row = rows[i * (rows.Length - 1) / Math.Max(1, count - 1)];
                var entry = JsonSerializer.Deserialize<Frame>(row, JsonSerializerOptions.Web);
                if (entry == null || !Regex.IsMatch(entry.File, @"\Aframes/[0-9]{6}\.jpg\z")) continue;
                string path = Path.Combine(folder, entry.File);
                if (!File.Exists(path) || !Plain(path) || new FileInfo(path).Length > DesktopCore.Limit) continue;
                using var codec = SKCodec.Create(path);
                if (codec == null || codec.Info.Width > 1600 || codec.Info.Height > 1000) continue;
                using var pixels = SKBitmap.Decode(codec, new SKImageInfo(codec.Info.Width, codec.Info.Height,
                    SKColorType.Rgba8888, SKAlphaType.Opaque));
                if (pixels == null) continue;
                string? name = await ReadFrame(engine, pixels, File.ReadAllBytes(path));
                samples.Add(new(entry.Time, name));
            }
            return new(samples);
        }
        catch (Exception) { return new(samples, true); } // OCR must not block a transcript.
    }

    internal static TesseractEngine Open() =>
        new(Path.Combine(AppContext.BaseDirectory, "tessdata"), "eng", EngineMode.LstmOnly);

    internal static async Task<string?> ReadFrame(TesseractEngine engine, SKBitmap pixels, byte[] jpeg)
    {
        using var image = Pix.LoadFromMemory(jpeg);
        using var page = engine.Process(image, PageSegMode.SparseText);
        using var it = page.GetIterator();
        const PageIteratorLevel level = PageIteratorLevel.TextLine;
        List<Label> labels = [];
        it.Begin();
        do
        {
            string? text = it.GetText(level)?.Trim();
            if (text is not { Length: >= 3 and <= 60 } || !text.Contains(' ') ||
                it.GetConfidence(level) < 60 || !it.TryGetBoundingBox(level, out var box)) continue;
            labels.Add(new(text, box.X1, box.Y1, box.Width, box.Height));
        } while (labels.Count < 256 && it.Next(level));
        return labels.Count == 0 ? null : await Identify(pixels.Width, pixels.Height, pixels.Bytes, labels.ToArray());
    }
#endif
}
