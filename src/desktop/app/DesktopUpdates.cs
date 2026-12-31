using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Notchscribe.Desktop;

internal static class DesktopUpdates
{
    const string Repo = "frabatx/notchscribe";
    static readonly HttpClient Client = new() { Timeout = TimeSpan.FromMinutes(3), MaxResponseContentBufferSize = 512 * 1024 * 1024 };
    static DesktopUpdates() => Client.DefaultRequestHeaders.UserAgent.ParseAdd("Notchscribe-Desktop/1");
    static async Task<(string Name, Uri Url, string Hash)?> Latest(bool includeBeta)
    {
        using var releases = JsonDocument.Parse(await Client.GetByteArrayAsync($"https://api.github.com/repos/{Repo}/releases?per_page=100"));
        return SelectUpdate(releases.RootElement, typeof(DesktopUpdates).Assembly.GetName().Version!, OperatingSystem.IsMacOS(), includeBeta);
    }

    // A shared release can contain builds with independent versions. Compare the Desktop
    // asset version, never the stable Mac tag. Keep accepting dedicated Desktop releases.
    internal static (string Name, Uri Url, string Hash)? SelectUpdate(JsonElement releases, Version installed, bool mac, bool includeBeta = false)
    {
        const string prefix = "Notchscribe-Desktop-";
        var suffix = mac ? "-mac-arm64.dmg" : "-win-x64-Setup.exe";
        var newest = installed;
        (string Tag, string Name, string? Digest)? latest = null;
        foreach (var release in releases.EnumerateArray())
        {
            if (release.GetProperty("draft").GetBoolean()) continue;
            // A stable client needs an explicit public release, even if a beta has a higher version.
            if (!includeBeta && (!release.TryGetProperty("prerelease", out var pre) || pre.ValueKind != JsonValueKind.False)) continue;
            var tag = release.GetProperty("tag_name").GetString()!;
            var match = Regex.Match(tag, @"\A(desktop-)?v([0-9]+\.[0-9]+\.[0-9]+)\z");
            if (!match.Success) continue;
            foreach (var asset in release.GetProperty("assets").EnumerateArray())
            {
                var name = asset.GetProperty("name").GetString()!;
                if (!name.StartsWith(prefix, StringComparison.Ordinal) || !name.EndsWith(suffix, StringComparison.Ordinal)) continue;
                var number = name[prefix.Length..^suffix.Length];
                if (match.Groups[1].Success && number != match.Groups[2].Value) continue;
                if (!Version.TryParse(number, out var version) || version.Build < 0 || version.Revision >= 0 ||
                    number != version.ToString() || version <= newest) continue;
                newest = version;
                latest = (tag, name, asset.TryGetProperty("digest", out var digest) ? digest.GetString() : null);
            }
        }
        if (latest is not { } found) return null;
        if (found.Digest is not { } hash || !Regex.IsMatch(hash, @"\Asha256:[0-9a-fA-F]{64}\z"))
            throw new InvalidOperationException("Release checksum unavailable.");
        return (found.Name, new Uri($"https://github.com/{Repo}/releases/download/{found.Tag}/{found.Name}"), hash[7..]);
    }

    internal static async Task<string> Check(bool includeBeta) => await Latest(includeBeta) is { } asset ?
        "Update available · " + asset.Name : "No newer Desktop release for this device.";
    internal static async Task<string> Download(bool includeBeta)
    {
        if (await Latest(includeBeta) is not { } asset) return "No newer Desktop release for this device.";
        var folder = Directory.CreateDirectory(Path.Combine(Preferences.Root, "Updates"));
        using var limit = new CancellationTokenSource(TimeSpan.FromMinutes(3));
        using var response = await Client.GetAsync(asset.Url, HttpCompletionOption.ResponseHeadersRead, limit.Token);
        response.EnsureSuccessStatusCode();
        await using var stream = await response.Content.ReadAsStreamAsync(limit.Token);
        await StoreVerified(stream, Path.Combine(folder.FullName, asset.Name), asset.Hash, limit.Token);
        WindowsPaths.Reveal(folder.FullName);
        return "Verified. Open the installer to update.";
    }

    // Only expose a complete, verified file. A cancelled download never poisons the next attempt.
    internal static async Task StoreVerified(Stream input, string path, string hash, CancellationToken token)
    {
        async Task<bool> Matches(string file)
        {
            await using var source = File.OpenRead(file);
            return Convert.ToHexString(await SHA256.HashDataAsync(source, token)).Equals(hash, StringComparison.OrdinalIgnoreCase);
        }
        if (File.Exists(path))
        {
            if (await Matches(path)) return;
            throw new InvalidOperationException("Another file uses this name. Move it out of Updates and retry.");
        }
        var staging = path + "." + Guid.NewGuid().ToString("N") + ".part";
        try
        {
            await using (var output = new FileStream(staging, FileMode.CreateNew, FileAccess.Write, FileShare.None, 81920, true))
            {
                var buffer = new byte[81920];
                int length;
                while ((length = await input.ReadAsync(buffer, token)) > 0)
                {
                    if (output.Position + length > Client.MaxResponseContentBufferSize)
                        throw new InvalidOperationException("Installer exceeds the download limit.");
                    await output.WriteAsync(buffer.AsMemory(0, length), token);
                }
                output.Flush(flushToDisk: true);
            }
            if (!await Matches(staging)) throw new InvalidOperationException("Checksum mismatch. Nothing was saved.");
            token.ThrowIfCancellationRequested();
            File.Move(staging, path);
        }
        finally { File.Delete(staging); }
    }
}
