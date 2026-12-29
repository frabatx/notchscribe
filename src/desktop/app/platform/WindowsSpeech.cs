using NAudio.Wave;
using SherpaOnnx;
using static Notchscribe.Desktop.WindowsModels;

namespace Notchscribe.Desktop;

// Decode each utterance once. The growing WAVs double as the queue, so inference
// can lag behind capture without blocking an audio callback or losing speech.
internal static class WindowsSpeech
{
    internal record Turn(double Start, double Duration, bool Mic, string Text, float[]? Vector);
    const int Rate = WindowsTrack.Rate;

    internal static VadModelConfig Detection(string model)
    {
        var vad = new VadModelConfig();
        vad.SileroVad.Model = model;
        vad.SileroVad.MinSilenceDuration = 0.48f;
        vad.SileroVad.MinSpeechDuration = 0.25f;
        vad.SileroVad.MaxSpeechDuration = 9;
        vad.SileroVad.WindowSize = 512;
        vad.SampleRate = Rate;
        return vad;
    }

    internal static Turn[] Read(string folder, WindowsModels models, string locale, bool recognize,
        Func<bool>? recording = null, Action<TranscriptLine[]>? captions = null, CancellationToken cancel = default)
    {
        if (!models.Verified()) throw new FileNotFoundException("Check speech models.");
        var config = new OfflineRecognizerConfig();
        config.FeatConfig.SampleRate = Rate;
        config.FeatConfig.FeatureDim = 80;
        config.ModelConfig.NumThreads = 2;
        config.ModelConfig.Tokens = models[Tokens];
        config.ModelConfig.Whisper.Encoder = models[Encoder];
        config.ModelConfig.Whisper.Decoder = models[Decoder];
        config.ModelConfig.Whisper.Language = locale switch { "it_IT" => "it", "en_US" => "en", _ => "" };
        config.ModelConfig.Whisper.Task = "transcribe";
        using var recognizer = new OfflineRecognizer(config);
        using var extractor = recognize ? new SpeakerEmbeddingExtractor(new SpeakerEmbeddingExtractorConfig
        {
            Model = models[Speaker], NumThreads = 2, Provider = "cpu"
        }) : null;

        var vad = Detection(models[Vad]);
        var turns = new List<Turn>();
        void Decode(bool mic, SpeechSegment speech, float[] lead)
        {
            cancel.ThrowIfCancellationRequested();
            using var stream = recognizer.CreateStream();
            var samples = speech.Samples;
            // Preserve consonants just before the VAD threshold. Keep this
            // context out of the embedding and the timestamp calculation.
            stream.AcceptWaveform(Rate, [.. lead, .. samples, .. new float[3200]]);
            recognizer.Decode(stream);
            string text = stream.Result.Text.ReplaceLineEndings(" ").Trim();
            if (text.Length == 0) return;
            float[]? vector = null;
            // The mic is the recorder's own track. Only call speakers need matching.
            if (!mic && extractor != null && samples.Length >= Rate)
            {
                using var voice = extractor.CreateStream();
                voice.AcceptWaveform(Rate, samples);
                voice.InputFinished();
                if (extractor.IsReady(voice))
                {
                    var value = extractor.Compute(voice);
                    if (value.Length == 256 && value.All(float.IsFinite)) vector = value;
                }
            }
            turns.Add(new((double)speech.Start / Rate, (double)samples.Length / Rate, mic, text, vector));
            if (recording?.Invoke() == true)
                captions?.Invoke(turns.TakeLast(14).OrderBy(t => t.Start)
                    .Select(t => new TranscriptLine((int)t.Start, t.Mic ? "Tu" : "Call", t.Text)).ToArray());
        }

        using var mic = new Input(Path.Combine(folder, "mic.wav"), vad, (s, lead) => Decode(true, s, lead));
        using var call = new Input(Path.Combine(folder, "call.wav"), vad, (s, lead) => Decode(false, s, lead));
        while (true)
        {
            cancel.ThrowIfCancellationRequested();
            bool active = recording?.Invoke() == true;
            if (mic.Read(active) | call.Read(active)) continue;
            if (!active) break;
            cancel.WaitHandle.WaitOne(200);
        }
        mic.End();
        call.End();
        return turns.OrderBy(t => t.Start).ToArray();
    }

    sealed class Input : IDisposable
    {
        readonly FileStream file;
        readonly VoiceActivityDetector detector;
        readonly Action<SpeechSegment, float[]> decode;
        readonly long offset;
        readonly byte[] bytes = new byte[1024];
        readonly float[] samples = new float[512];

        internal Input(string path, VadModelConfig config, Action<SpeechSegment, float[]> decode)
        {
            this.decode = decode;
            file = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            try
            {
                // Use NAudio to locate the data chunk. Its declared length changes
                // until Stop, so follow the samples directly from that offset.
                using var wav = new WaveFileReader(file);
                var format = wav.WaveFormat;
                if (format.Encoding != WaveFormatEncoding.Pcm || format.SampleRate != Rate ||
                    format.Channels != 1 || format.BitsPerSample != 16) throw new InvalidDataException();
                wav.Position = 0;
                offset = file.Position;
                detector = new VoiceActivityDetector(config, 24);
            }
            catch { file.Dispose(); throw; }
        }

        internal bool Read(bool active)
        {
            long left = file.Length - file.Position;
            if (left <= 0 || (active && left < bytes.Length)) return false;
            int n = (int)Math.Min(left, bytes.Length);
            file.ReadExactly(bytes, 0, n);
            Array.Clear(samples);
            for (int i = 0; i + 1 < n; i += 2)
                samples[i / 2] = BitConverter.ToInt16(bytes, i) / 32768f;
            detector.AcceptWaveform(samples);
            Drain();
            return true;
        }

        internal void End() { detector.Flush(); Drain(); }
        void Drain()
        {
            while (!detector.IsEmpty())
            {
                var segment = detector.Front();
                int count = Math.Clamp(segment.Start, 0, Rate / 5);
                var context = new byte[count * 2];
                var lead = new float[count];
                int n = RandomAccess.Read(file.SafeFileHandle, context, offset + (segment.Start - count) * 2L);
                for (int i = 0; i < n / 2; i++) lead[i] = BitConverter.ToInt16(context, i * 2) / 32768f;
                decode(segment, lead);
                detector.Pop();
            }
        }
        public void Dispose() { file.Dispose(); detector.Dispose(); }
    }
}
