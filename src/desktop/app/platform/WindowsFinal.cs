using NAudio.Wave;
using SherpaOnnx;

namespace Notchscribe.Desktop;

// Use the entire track after Stop. A speech detector may miss quiet words,
// and a live caption boundary is often too early to resolve the last word.
internal static class WindowsFinal
{
    internal record Word(string Text, double Start, double End, bool Mic);
    const int Rate = WindowsTrack.Rate;
    // As on Mac, use 187 encoder frames of 80 ms and target 2 s of context.
    const int Frame = 1280, Window = 187 * Frame, Step = Window - Rate * 2;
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

    // Search on the encoder grid. Prefer a quiet pause within four seconds,
    // then a local dip within half a second. Always keep six frames of overlap.
    // The nominal stride stays fixed so an early pause cannot accumulate drift.
    internal static long Next(WaveFileReader wave, long previous, long goal)
    {
        long length = wave.Length / 2;
        long lo = Math.Max(previous + Frame, goal - 50 * Frame);
        long hi = Math.Min(Math.Min(length - 1, previous + Window - 6 * Frame), goal + 50 * Frame);
        long offset = lo - Frame;
        wave.Position = offset * 2;
        var samples = new float[Math.Min(length, hi + Frame) - offset];
        if (wave.ToSampleProvider().Read(samples, 0, samples.Length) != samples.Length) throw new EndOfStreamException();
        var energy = new List<(long Pos, double Power)>();
        for (long pos = lo; pos <= hi; pos += Frame)
        {
            double sum = 0;
            int first = (int)(pos - lo), end = Math.Min(first + 2 * Frame, samples.Length);
            for (int j = first; j < end; j++) sum += samples[j] * samples[j];
            energy.Add((pos, sum / (end - first)));
        }
        foreach (var (radius, ratio) in new[] { (50, 0.05), (6, 0.35) })
        {
            var ranked = energy.Where(e => Math.Abs(e.Pos - goal) <= radius * Frame).OrderBy(e => e.Power).ToArray();
            if (ranked.Length > 0 && ranked[0].Power <= ranked[ranked.Length / 2].Power * ratio)
                return ranked[0].Pos;
        }
        return Math.Min(goal, hi);
    }

    static IEnumerable<Word> Track(OfflineRecognizer engine, string path, bool mic)
    {
        using var wav = new WaveFileReader(path);
        if (wav.WaveFormat is not { SampleRate: Rate, Channels: 1, BitsPerSample: 16, Encoding: WaveFormatEncoding.Pcm })
            throw new InvalidDataException();
        var source = wav.ToSampleProvider();
        long length = wav.Length / 2;
        long offset = 0, accept = 0;
        for (long goal = Step; offset < length; goal += Step)
        {
            wav.Position = offset * 2;
            var samples = new float[Math.Min(Window, length - offset)];
            if (source.Read(samples, 0, samples.Length) != samples.Length) throw new EndOfStreamException();
            bool last = offset + Window >= length;
            long next = last ? length : Next(wav, offset, goal);
            long cut = last ? long.MaxValue : (offset + Window + next) / 2;
            if (samples.Any(x => Math.Abs(x) > 0.001f))
            {
                using var stream = engine.CreateStream();
                stream.AcceptWaveform(Rate, samples);
                engine.Decode(stream);
                var result = stream.Result;
                foreach (var word in Merge(result.Tokens, result.Timestamps, offset, mic, accept, cut)) yield return word;
            }
            offset = next;
            accept = cut;
        }
    }

    internal static IEnumerable<Word> Merge(string[] tokens, float[]? times, long offset, bool mic, long accept, long cut)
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
        return words.Where(w => w.Text.Length != 0 && w.Start >= accept / (double)Rate && w.Start < cut / (double)Rate);
    }
}
