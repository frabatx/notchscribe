using System.Security.Cryptography;

namespace Notchscribe.Desktop;

internal enum SpeechPack { Live, Parakeet, LegacyParakeet }

// Model files are optional and stay outside both the executable and the recordings.
internal sealed class WindowsModels(string directory, SpeechPack pack = SpeechPack.Live)
{
    const string Whisper = "https://huggingface.co/csukuangfj/sherpa-onnx-whisper-tiny/resolve/65176e2deb88badc814a94058666cadccc29b61c/";
    const string Release = "https://github.com/k2-fsa/sherpa-onnx/releases/download/";
    internal const string Encoder = "tiny-encoder.int8.onnx", Decoder = "tiny-decoder.int8.onnx",
        Tokens = "tiny-tokens.txt", Vad = "silero_vad.onnx", Speaker = "speaker.onnx";
    const string VadHash = "9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6";
    internal string? VerifiedVad => Matches(this[Vad], VadHash) ? this[Vad] : null;

    const string Parakeet = "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/1b9656b62082e659d631466eedad15e7fa75b2e0/";
    const string Full = "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3/resolve/af7aa55bc3d5b541b3de3d9fe60d4da1b11c1313/";
    internal WindowsModels Final => new(directory, SpeechPack.Parakeet);
    internal bool IsFinal => pack != SpeechPack.Live;
    internal bool MixedPrecision => pack == SpeechPack.Parakeet;
    internal string FinalDecoder => this[MixedPrecision ? "decoder.onnx" : "decoder.int8.onnx"];
    internal string FinalJoiner => this[MixedPrecision ? "joiner.onnx" : "joiner.int8.onnx"];

    // An interrupted upgrade leaves the previous complete pair usable. Pick
    // one manifest for the entire transcription, then verify it before use.
    internal WindowsModels? InstalledFinal
    {
        get
        {
            var current = Final;
            if (current.Installed) return current;
            var legacy = new WindowsModels(directory, SpeechPack.LegacyParakeet);
            return legacy.Installed ? legacy : null;
        }
    }

    readonly (string Name, string Url, string Hash, long Bytes)[] Files = pack != SpeechPack.Live ? [
        ("encoder.int8.onnx", Parakeet + "encoder.int8.onnx", "75746d7d8c3c386eb12e4a853f97bc821c577f2635aba078777ed3466c5dfd2f", 653312901),
        pack == SpeechPack.Parakeet
            ? ("decoder.onnx", Full + "decoder.onnx", "e092c9be5f8d9311dbdbc78da67908adc88fd09f5399525c8aa180349c6bb82f", 47233744)
            : ("decoder.int8.onnx", Parakeet + "decoder.int8.onnx", "0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5", 11845274),
        pack == SpeechPack.Parakeet
            ? ("joiner.onnx", Full + "joiner.onnx", "3bf9d09c88298ce62d373b9d4a3e08a871e4c7576250eecc06aa24ad0b4d2103", 25286331)
            : ("joiner.int8.onnx", Parakeet + "joiner.int8.onnx", "cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98", 6355277),
        ("tokens.txt", Parakeet + "tokens.txt", "d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d", 93939)
    ] : [
        (Encoder, Whisper + Encoder, "d24fb083ae3b1041fc24e97971d60e280c9342201fbb67b0ab428a8b4a51a434", 12937772),
        (Decoder, Whisper + Decoder, "d2fece8dd42771f1df975c6c0445770d0c292bf7547c2cae04a6c0cc57540925", 89855401),
        (Tokens, Whisper + Tokens, "b34b360dbb493e781e479794586d661700670d65564001f23024971d1f2fa126", 816730),
        (Vad, Release + "asr-models/" + Vad, VadHash, 643854),
        (Speaker, Release + "speaker-recongition-models/wespeaker_en_voxceleb_resnet34.onnx",
            "6928c40c3b5c695352998c261cb6f2250c4e52a991e324c0f63c2e10fe7c31f8", 26534404)
    ];

    internal string this[string name] => Path.Combine(directory, name);
    internal bool Installed => Files.All(f => File.Exists(this[f.Name]));
    internal bool Verified() => Files.All(f => Matches(this[f.Name], f.Hash));
    static bool Matches(string path, string hash)
    {
        if (!File.Exists(path)) return false;
        using var stream = File.OpenRead(path);
        return Convert.ToHexStringLower(SHA256.HashData(stream)) == hash;
    }

    internal async Task Install(IProgress<(int Done, int Total)>? progress = null)
    {
        Directory.CreateDirectory(directory);
        using var client = new HttpClient { Timeout = TimeSpan.FromMinutes(10) };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("Notchscribe-Desktop");
        var missing = Files.Where(file => !Matches(this[file.Name], file.Hash)).ToArray();
        int total = (int)Math.Ceiling(missing.Sum(file => file.Bytes) / 1_000_000d);
        long count = 0;
        foreach (var file in missing)
        {
            string target = this[file.Name];
            string temp = target + "." + Guid.NewGuid().ToString("N") + ".part";
            try
            {
                using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(10));
                using var data = await client.GetStreamAsync(file.Url, timeout.Token);
                await using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.Write))
                {
                    var bytes = new byte[65536];
                    int n;
                    while ((n = await data.ReadAsync(bytes, timeout.Token)) > 0)
                    {
                        if (output.Length + n > file.Bytes) throw new InvalidDataException();
                        await output.WriteAsync(bytes.AsMemory(0, n), timeout.Token);
                        count += n;
                        progress?.Report(((int)(count / 1_000_000), total));
                    }
                }
                if (!Matches(temp, file.Hash)) throw new InvalidDataException();
                File.Move(temp, target, true);
            }
            finally { File.Delete(temp); }
        }
    }
}
