using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using NAudio.Wave;

namespace Notchscribe.Desktop;

internal sealed record WindowsPaths(string Recordings, string Data)
{
    internal static WindowsPaths Local() => new(
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), "Notchscribe Desktop"),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Notchscribe Desktop"));

    internal WindowsModels Models => new(Path.Combine(Data, "models"));
    internal static void Reveal(string folder)
    {
        if (Directory.Exists(folder)) Process.Start(new ProcessStartInfo(folder) { UseShellExecute = true });
    }
}

// WASAPI can stop delivering packets while the output is silent. Both tracks use
// the same monotonic clock, including after a gap, a mute or a device switch.
internal sealed class WindowsTrack : IDisposable
{
    internal const int Rate = 16000;
    readonly WaveFileWriter writer;
    static readonly byte[] Silence = new byte[Rate * 2];
    long samples, flushed;
    int peak;
    bool muted;
    double resume;

    internal WindowsTrack(string path)
    {
        writer = new WaveFileWriter(new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.Read),
            new WaveFormat(Rate, 16, 1));
        writer.Flush();
    }

    void Pad(long end)
    {
        while (samples < end)
        {
            int n = (int)Math.Min(end - samples, Rate);
            writer.Write(Silence, 0, n * 2);
            samples += n;
        }
    }

    internal void Mute(bool value, double time)
    {
        lock (writer)
        {
            muted = value;
            resume = time;
            peak = 0;
        }
    }

    internal void Push(byte[] data, int bytes, double time)
    {
        lock (writer)
        {
            long end = (long)(time * Rate);
            long start = end - bytes / 2;
            if (muted || (resume > 0 && start < resume * Rate)) { Pad(end); return; }
            if (resume > 0) { Pad(start); resume = 0; }
            // Ignore small deviations in callback timing, but correct sustained drift.
            if (start - samples > Rate / 12) Pad(start);
            int skip = samples - start > Rate / 12 ? (int)Math.Min(bytes, (samples - start) * 2) : 0;
            for (int i = skip; i + 1 < bytes; i += 2)
                peak = Math.Max(peak, Math.Abs((int)BitConverter.ToInt16(data, i)));
            writer.Write(data, skip, bytes - skip);
            samples += (bytes - skip) / 2;
        }
    }

    internal int Meter(double time)
    {
        lock (writer)
        {
            Pad((long)((time - 0.3) * Rate));
            if (samples - flushed >= Rate) { writer.Flush(); flushed = samples; }
            int value = (int)Math.Min(100, Math.Sqrt(peak / 32768d) * 140);
            peak = 0;
            return value;
        }
    }

    internal long Samples => samples;
    internal void Complete(long end) => Pad(end);
    public void Dispose() => writer.Dispose();
}

internal sealed class WindowsMeeting : IDisposable
{
    internal readonly string Folder;
    internal readonly WindowsTrack Mic, Call;
    internal readonly Stopwatch Clock = new();
    int frames;
    byte[]? previous;
    internal double Time => Clock.Elapsed.TotalSeconds;
    internal static string CreateFolder(string root)
    {
        Directory.CreateDirectory(root);
        var name = DateTime.Now.ToString("yyyy-MM-dd HH-mm-ss", CultureInfo.InvariantCulture);
        string folder = Path.Combine(root, name);
        // Never reuse a previous session, even on a double click or clock change.
        if (Directory.Exists(folder)) folder += "-" + Guid.NewGuid().ToString("N");
        string staging = Path.Combine(root, "." + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(staging);
        Directory.Move(staging, folder);
        return folder;
    }

    internal WindowsMeeting(string folder, string source, string locale, bool recognize, RecordingPreset? selected = null, string owner = "You")
    {
        Folder = folder;
        var (kind, preset) = source.Split(':', 2)[0] switch
        {
            "audio" => ("audio", "Audio only"),
            "app" => ("app", "Application"),
            "window" => ("window", "Window"),
            _ => ("display", "Full screen")
        };
        File.WriteAllText(Path.Combine(folder, "meeting.json"), JsonSerializer.Serialize(new
        {
            title = "Recording", started = DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture),
            recorder = owner, source = kind, preset = selected?.Name ?? preset,
            writeNote = false, headphones = selected?.Headphones ?? false, voiceLibrary = recognize && locale != "off", locale,
            readSpeakerNames = recognize && locale != "off"
        }));
        Mic = new(Path.Combine(folder, "mic.wav"));
        try { Call = new(Path.Combine(folder, "call.wav")); }
        catch { Mic.Dispose(); throw; }
    }

    void Append(string file, object entry) =>
        File.AppendAllText(Path.Combine(Folder, file), JsonSerializer.Serialize(entry) + "\n");

    internal void Mute(bool off)
    {
        double time = Time;
        Mic.Mute(off, time);
        Append("muted.jsonl", new { time, off });
    }
    internal void Gap(double start, double end, bool microphone, bool call) =>
        Append("interruptions.jsonl", new { start, end, microphone, call });
    internal void Mark(string note) => Append("markers.jsonl", new { time = Time, note });
    internal void Picture(byte[] jpeg)
    {
        if (previous != null && previous.AsSpan().SequenceEqual(jpeg)) return;
        Directory.CreateDirectory(Path.Combine(Folder, "frames"));
        string file = $"{++frames:000000}.jpg";
        File.WriteAllBytes(Path.Combine(Folder, "frames", file), jpeg);
        Append("frames.jsonl", new { time = Time, file = "frames/" + file });
        previous = jpeg;
    }
    internal void Finish(string points)
    {
        long end = Math.Max((long)(Time * WindowsTrack.Rate), Math.Max(Mic.Samples, Call.Samples));
        Mic.Complete(end);
        Call.Complete(end);
        if (!string.IsNullOrWhiteSpace(points)) File.WriteAllText(Path.Combine(Folder, "punti.md"), points);
    }
    public void Dispose()
    {
        try { Mic.Dispose(); }
        finally { Call.Dispose(); }
    }
}
