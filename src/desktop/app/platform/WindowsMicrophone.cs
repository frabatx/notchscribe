using SherpaOnnx;

namespace Notchscribe.Desktop;

// Only the decoder's temporary microphone buffer is modified. Detect quiet
// stretches independently so a loud neighbour cannot mask a soft reply.
internal static class WindowsMicrophone
{
    const int Rate = WindowsTrack.Rate, Block = Rate / 10, Frame = 512;
    // Linear PCM peak levels, about -34, -48 and -76 dBFS respectively.
    const float Quiet = 0.02f, VeryQuiet = 0.004f, Floor = 0.00015f;

    // A negative result still allows isolated replies with a clear local peak.
    internal static bool Prepare(float[] samples, VoiceActivityDetector detector)
    {
        var peaks = new float[(samples.Length + Block - 1) / Block];
        for (int i = 0; i < samples.Length; i++)
            peaks[i / Block] = Math.Max(peaks[i / Block], Math.Abs(samples[i]));

        float loudest = peaks.Max();
        if (loudest < Floor) return false;
        if (loudest <= Quiet)
            return Boost(samples, loudest, detector, mixed: false) || HasSpeech(samples, detector);

        for (int i = 0; i < peaks.Length;)
        {
            if (peaks[i] > VeryQuiet) { i++; continue; }
            int first = i;
            float peak = 0;
            while (i < peaks.Length && peaks[i] <= VeryQuiet)
            {
                peak = Math.Max(peak, peaks[i]);
                i++;
            }
            // Inside a louder window require a full second at the lower level.
            if (i - first >= 10 && peak >= Floor)
                Boost(samples.AsSpan(first * Block, Math.Min(i * Block, samples.Length) - first * Block),
                    peak, detector, mixed: true);
        }
        return loudest >= 0.08f || HasSpeech(samples, detector);
    }

    // A detector trained on phrases may miss "yes" or "thank you". Only
    // rescue a short response with a clear peak near each word.
    internal static bool ShortReply(float[] samples, long offset, WindowsFinal.Word[] words)
    {
        return words.Length is 1 or 2 && words.All(word => Audible(samples, offset, word));
    }

    static bool Audible(float[] samples, long offset, WindowsFinal.Word word)
    {
        int first = Math.Max(0, (int)(word.Start * Rate - offset) - Block);
        int end = Math.Min(samples.Length, (int)(word.End * Rate - offset) + Block);
        for (int i = first; i < end; i++)
            if (Math.Abs(samples[i]) >= Quiet) return true;
        return false;
    }

    static bool Boost(Span<float> samples, float peak, VoiceActivityDetector detector, bool mixed)
    {
        // Compare quiet and loud 32 ms frames before lifting the noise floor.
        // Require 12 dB of contrast, or 6 dB for very faint speech and quiet
        // replies between louder voices. Silero still has to confirm speech.
        var energy = new double[samples.Length / Frame];
        if (energy.Length < 4) return false;
        for (int i = 0; i < energy.Length * Frame; i++) energy[i / Frame] += samples[i] * samples[i];
        Array.Sort(energy);
        double low = energy[energy.Length / 10], high = energy[energy.Length * 19 / 20];
        int contrast = mixed || peak <= 0.002f ? 4 : 16;
        if (high <= contrast * low) return false;
        // A quiet reply next to ordinary speech needs a higher target to
        // remain audible in the same decoder window. Leave ample headroom.
        float gain = mixed ? Math.Min(128, 0.2f / peak) : Math.Clamp(0.08f / peak, 8, 64);
        var candidate = samples.ToArray();
        for (int i = 0; i < candidate.Length; i++) candidate[i] *= gain;
        if (mixed && high < 16 * low) ReduceNoise(candidate);
        if (!HasSpeech(candidate, detector)) return false;
        // Ramp across 20 ms at both edges without moving any word times.
        for (int i = 0; i < samples.Length; i++)
        {
            float weight = Math.Min(1, Math.Min(i, samples.Length - 1 - i) / (Rate * 0.02f));
            samples[i] += (candidate[i] - samples[i]) * weight;
        }
        return true;
    }

    // Two one-pole filters for low rumble and high hiss at 16 kHz.
    // Only the low-contrast candidate goes through this narrower band.
    static void ReduceNoise(float[] candidate)
    {
        float bass = 0, voice = 0;
        for (int i = 0; i < candidate.Length; i++)
        {
            bass += 0.055f * (candidate[i] - bass);
            voice += 0.7f * (candidate[i] - bass - voice);
            candidate[i] = voice;
        }
    }

    static bool HasSpeech(float[] samples, VoiceActivityDetector detector)
    {
        detector.Clear();
        detector.Reset();
        for (int i = 0; i < samples.Length; i += Frame)
            detector.AcceptWaveform(samples[i..Math.Min(i + Frame, samples.Length)]);
        detector.Flush();
        return !detector.IsEmpty();
    }
}
