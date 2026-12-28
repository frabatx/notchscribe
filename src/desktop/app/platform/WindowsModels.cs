using System.Security.Cryptography;

namespace Notchscribe.Desktop;

// Model files are optional and stay outside both the executable and the recordings.
internal sealed class WindowsModels(string directory)
{
    const string Whisper = "https://huggingface.co/csukuangfj/sherpa-onnx-whisper-tiny/resolve/65176e2deb88badc814a94058666cadccc29b61c/";
    const string Release = "https://github.com/k2-fsa/sherpa-onnx/releases/download/";
    internal const string Encoder = "tiny-encoder.int8.onnx", Decoder = "tiny-decoder.int8.onnx",
        Tokens = "tiny-tokens.txt", Vad = "silero_vad.onnx", Speaker = "speaker.onnx";

    static readonly (string Name, string Url, string Hash, long Bytes)[] Files = [
        (Encoder, Whisper + Encoder, "d24fb083ae3b1041fc24e97971d60e280c9342201fbb67b0ab428a8b4a51a434", 12937772),
        (Decoder, Whisper + Decoder, "d2fece8dd42771f1df975c6c0445770d0c292bf7547c2cae04a6c0cc57540925", 89855401),
        (Tokens, Whisper + Tokens, "b34b360dbb493e781e479794586d661700670d65564001f23024971d1f2fa126", 816730),
        (Vad, Release + "asr-models/" + Vad, "9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6", 643854),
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

    internal async Task Install(IProgress<int>? progress = null)
    {
        Directory.CreateDirectory(directory);
        using var client = new HttpClient { Timeout = TimeSpan.FromMinutes(10) };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("Notchscribe-Desktop");
        long count = 0;
        foreach (var file in Files)
        {
            string target = this[file.Name];
            if (Matches(target, file.Hash)) { count += file.Bytes; continue; }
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
                        progress?.Report((int)(count / 1_000_000));
                    }
                }
                if (!Matches(temp, file.Hash)) throw new InvalidDataException();
                File.Move(temp, target, true);
            }
            finally { File.Delete(temp); }
        }
    }
}
