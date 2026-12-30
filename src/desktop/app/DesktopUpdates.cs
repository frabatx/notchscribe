using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;

namespace Notchscribe.Desktop;

internal static class DesktopUpdates
{
    const string Repo = "frabatx/notchscribe";
    static readonly HttpClient Client = new() { Timeout = TimeSpan.FromMinutes(3), MaxResponseContentBufferSize = 512 * 1024 * 1024 };
    static DesktopUpdates() => Client.DefaultRequestHeaders.UserAgent.ParseAdd("Notchscribe-Desktop/1");
    static async Task<(string Name, Uri Url, string Hash)?> Latest()
    {
        using var releases = JsonDocument.Parse(await Client.GetByteArrayAsync($"https://api.github.com/repos/{Repo}/releases"));
        var suffix = OperatingSystem.IsMacOS() ? "-mac-arm64.dmg" : "-win-x64-Setup.exe";
        foreach (var release in releases.RootElement.EnumerateArray())
        {
            string tag = release.GetProperty("tag_name").GetString()!;
            if (!tag.StartsWith("desktop-v") || !Version.TryParse(tag[9..], out var version) ||
                release.GetProperty("draft").GetBoolean()) continue;
            if (version <= typeof(DesktopUpdates).Assembly.GetName().Version) continue;
            foreach (var asset in release.GetProperty("assets").EnumerateArray())
            {
                var name = asset.GetProperty("name").GetString()!;
                if (name != $"Notchscribe-Desktop-{tag[9..]}{suffix}") continue;
                if (!asset.TryGetProperty("digest", out var digest) || digest.GetString() is not { Length: 71 } hash ||
                    !hash.StartsWith("sha256:")) throw new InvalidOperationException("Release checksum unavailable.");
                return (name, new Uri($"https://github.com/{Repo}/releases/download/{tag}/{name}"), hash[7..]);
            }
        }
        return null;
    }
    internal static async Task<string> Check() => await Latest() is { } asset ?
        "Update available · " + asset.Name : "No newer Desktop release for this device.";
    internal static async Task<string> Download()
    {
        if (await Latest() is not { } asset) return "No newer Desktop release for this device.";
        byte[] file = await Client.GetByteArrayAsync(asset.Url);
        if (!Convert.ToHexString(SHA256.HashData(file)).Equals(asset.Hash, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Checksum mismatch. Nothing was saved.");
        var dir = Directory.CreateDirectory(Path.Combine(Preferences.Root, "Updates"));
        var path = Path.Combine(dir.FullName, asset.Name);
        if (!File.Exists(path)) await File.WriteAllBytesAsync(path, file);
        if (!Convert.ToHexString(SHA256.HashData(await File.ReadAllBytesAsync(path))).Equals(asset.Hash, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Another file already uses this name.");
        WindowsPaths.Reveal(dir.FullName);
        return "Verified. Open the installer to update.";
    }
}
