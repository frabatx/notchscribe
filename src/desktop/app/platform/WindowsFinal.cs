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
            config.ModelConfig.Transducer.Decoder = models.FinalDecoder;
            config.ModelConfig.Transducer.Joiner = models.FinalJoiner;
            config.ModelConfig.ModelType = "nemo_transducer";
            using var engine = new OfflineRecognizer(config);
            using var detector = models.VerifiedVad is { } vad
                ? new VoiceActivityDetector(WindowsSpeech.Detection(vad), 24) : null;
            return Track(engine, Path.Combine(folder, "call.wav"), false, null)
                .Concat(Track(engine, Path.Combine(folder, "mic.wav"), true, detector))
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

    static IEnumerable<Word> Track(OfflineRecognizer engine, string path, bool mic, VoiceActivityDetector? detector)
    {
        using var wav = new WaveFileReader(path);
        if (wav.WaveFormat is not { SampleRate: Rate, Channels: 1, BitsPerSample: 16, Encoding: WaveFormatEncoding.Pcm })
            throw new InvalidDataException();
        var source = wav.ToSampleProvider();
        long length = wav.Length / 2, offset = 0;
        Word[] pending = [];
        double boundary = 0;
        for (long goal = Step; offset < length; goal += Step)
        {
            wav.Position = offset * 2;
            var samples = new float[Math.Min(Window, length - offset)];
            if (source.Read(samples, 0, samples.Length) != samples.Length) throw new EndOfStreamException();
            bool last = offset + Window >= length;
            long next = last ? length : Next(wav, offset, goal);
            Word[] current = [];
            bool supported = detector == null || WindowsMicrophone.Prepare(samples, detector);
            if (samples.Any(x => Math.Abs(x) > 0.001f))
            {
                using var stream = engine.CreateStream();
                stream.AcceptWaveform(Rate, samples);
                engine.Decode(stream);
                var result = stream.Result;
                current = Words(result.Tokens, result.Timestamps, offset, mic);
                if (!supported && !WindowsMicrophone.ShortReply(samples, offset, current)) current = [];
            }
            // Hold one window until its neighbour is available. The same
            // spoken word can fall on opposite sides of the time cutoff.
            var (keep, skip) = Align(pending, current, boundary, offset / (double)Rate);
            for (int i = 0; i < keep; i++) yield return pending[i];
            pending = current[skip..];
            boundary = (offset + Window + next) / (2d * Rate);
            offset = next;
        }
        foreach (var word in pending) yield return word;
    }

    internal static Word[] Words(string[] tokens, float[]? times, long offset, bool mic)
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
            else
            {
                // Punctuation can arrive at the next utterance, seconds later.
                // Keep its text without extending the voice into another turn.
                var previous = words[^1];
                words[^1] = previous with
                {
                    Text = previous.Text + token,
                    End = token.Any(char.IsLetterOrDigit) ? start + 0.08 : previous.End
                };
            }
        }
        return words.Where(w => w.Text.Length != 0).ToArray();
    }

    // Compare normalized text only to locate the cut. The emitted words retain
    // their spelling, punctuation and timing from the original decoding.
    internal static (int Keep, int Skip) Align(Word[] left, Word[] right, double boundary, double rightStart)
    {
        static string Key(Word word) => new(word.Text.Where(char.IsLetterOrDigit).ToArray());
        static bool Repeated(Word[] words, int i, int direction, string key)
        {
            int other = i + direction;
            return other >= 0 && other < words.Length && Math.Abs(words[i].Start - words[other].Start) < 0.6 &&
                string.Equals(key, Key(words[other]), StringComparison.OrdinalIgnoreCase);
        }
        int keep = left.TakeWhile(w => w.Start < boundary).Count();
        int skip = right.TakeWhile(w => w.Start < boundary).Count();
        double best = double.PositiveInfinity;
        // Allow four encoder frames of drift plus rounding of float timestamps.
        const double radius = 10d * Frame / Rate, tolerance = 4d * Frame / Rate + 0.00001;
        for (int i = 0; i < left.Length; i++)
        {
            double a = left[i].Start;
            if (Math.Abs(a - boundary) > radius) continue;
            var key = Key(left[i]);
            if (key.Length == 0) continue;
            for (int j = 0; j < right.Length; j++)
            {
                double b = right[j].Start;
                double drift = Math.Abs(a - b);
                // With less than a second of overlap the first word on the right
                // can be timed late. If the left decoder guessed a final word at
                // the cut, prefer the continuation with full context. Never use
                // this wider tolerance for standalone words or short fillers.
                bool clipped = j == 0 && right.Length > 1 && i == left.Length - 2 && key.Length >= 4 &&
                    boundary - rightStart < 0.5 && a < boundary && b >= boundary &&
                    left[^1].Start < boundary && left[^1].End >= boundary && b <= left[^1].End + 0.08 + 0.00001;
                if (drift > (clipped ? 2 * tolerance : tolerance) || left[i].Mic != right[j].Mic ||
                    !string.Equals(key, Key(right[j]), StringComparison.OrdinalIgnoreCase)) continue;
                if (i > 0 && left[i - 1].Start > b || j + 1 < right.Length && a > right[j + 1].Start) continue;
                // In "no, no", never align the first "no" with the second.
                if (Repeated(left, i, -1, key) != Repeated(right, j, -1, key) ||
                    Repeated(left, i, 1, key) != Repeated(right, j, 1, key)) continue;
                double middle = (a + b) / 2;
                double cost = Math.Abs(middle - boundary) + drift;
                if (cost >= best) continue;
                best = cost;
                // Both indices refer to the same occurrence. Take it from
                // whichever window has more context, exactly once.
                int include = middle < boundary ? 1 : 0;
                keep = i + include;
                skip = j + include;
            }
        }
        return (keep, skip);
    }
}
