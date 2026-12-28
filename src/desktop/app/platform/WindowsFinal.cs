using NAudio.Wave;
using SherpaOnnx;

namespace Notchscribe.Desktop;

// Use the entire track after Stop. A speech detector may miss quiet words,
// and a live caption boundary is often too early to resolve the last word.
internal static class WindowsFinal
{
    internal record Word(string Text, double Start, double End, bool Mic);
    const int Rate = WindowsTrack.Rate;
    // The Mac decoder uses 187 encoder frames (80 ms each), with 2 s of context.
    const int Window = 187 * 1280, Step = Window - Rate * 2;
    static readonly SemaphoreSlim Decoder = new(1, 1);

    internal static Word[] Read(string folder, WindowsModels models)
    {
        Decoder.Wait();
        try
        {
            if (!models.IsFinal || !models.Verified()) throw new InvalidDataException();
            var config = new OfflineRecognizerConfig();
            config.FeatConfig.SampleRate = Rate;
            config.FeatConfig.FeatureDim = 80;
            config.ModelConfig.NumThreads = 3;
            config.ModelConfig.Tokens = models["tokens.txt"];
            config.ModelConfig.Transducer.Encoder = models["encoder.int8.onnx"];
            config.ModelConfig.Transducer.Decoder = models["decoder.int8.onnx"];
            config.ModelConfig.Transducer.Joiner = models["joiner.int8.onnx"];
            config.ModelConfig.ModelType = "nemo_transducer";
            using var engine = new OfflineRecognizer(config);
            return Track(engine, Path.Combine(folder, "call.wav"), false)
                .Concat(Track(engine, Path.Combine(folder, "mic.wav"), true))
                .OrderBy(w => w.Start).ToArray();
        }
        finally { Decoder.Release(); }
    }

    static IEnumerable<Word> Track(OfflineRecognizer engine, string path, bool mic)
    {
        using var wav = new WaveFileReader(path);
        if (wav.WaveFormat is not { SampleRate: Rate, Channels: 1, BitsPerSample: 16, Encoding: WaveFormatEncoding.Pcm })
            throw new InvalidDataException();
        var source = wav.ToSampleProvider();
        long length = wav.Length / 2;
        for (long offset = 0; offset < length; offset += Step)
        {
            wav.Position = offset * 2;
            var samples = new float[Math.Min(Window, length - offset)];
            if (source.Read(samples, 0, samples.Length) != samples.Length) throw new EndOfStreamException();
            bool last = offset + Window >= length;
            if (samples.Any(x => Math.Abs(x) > 0.001f))
            {
                using var stream = engine.CreateStream();
                stream.AcceptWaveform(Rate, samples);
                engine.Decode(stream);
                var result = stream.Result;
                foreach (var word in Merge(result.Tokens, result.Timestamps, offset, last, mic)) yield return word;
            }
            if (last) yield break;
        }
    }

    internal static IEnumerable<Word> Merge(string[] tokens, float[]? times, long offset, bool last, bool mic)
    {
        // sherpa returns null timestamps for chunks with no decoded speech.
        if (tokens.Length == 0) return [];
        if (times == null || tokens.Length != times.Length) throw new InvalidDataException();
        var words = new List<Word>();
        for (int i = 0; i < tokens.Length; i++)
        {
            var token = tokens[i].Replace('▁', ' ').ReplaceLineEndings(" ");
            if (!float.IsFinite(times[i]) || times[i] < 0 || times[i] > 16) throw new InvalidDataException();
            double start = offset / (double)Rate + times[i];
            if (token.StartsWith(' ') || words.Count == 0) words.Add(new(token.Trim(), start, start + 0.08, mic));
            else words[^1] = words[^1] with { Text = words[^1].Text + token, End = start + 0.08 };
        }
        // Split the overlap at its midpoint, never in the middle of a word.
        return words.Where(w => w.Text.Length != 0 && (offset == 0 || w.Start >= offset / (double)Rate + 1)
            && (last || w.Start < (offset + Window) / (double)Rate - 1));
    }
}
