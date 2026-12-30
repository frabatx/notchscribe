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
    static async Task<(string Name, Uri Url, string Hash)?> Latest()
    {
        using var releases = JsonDocument.Parse(await Client.GetByteArrayAsync($"https://api.github.com/repos/{Repo}/releases"));
        return SelectUpdate(releases.RootElement, typeof(DesktopUpdates).Assembly.GetName().Version!, OperatingSystem.IsMacOS());
    }

    // A shared release can contain builds with independent versions. Compare the Desktop
    // asset version, never the stable Mac tag. Keep accepting dedicated Desktop releases.
    internal static (string Name, Uri Url, string Hash)? SelectUpdate(JsonElement releases, Version installed, bool mac)
    {
        const string prefix = "Notchscribe-Desktop-";
        var suffix = mac ? "-mac-arm64.dmg" : "-win-x64-Setup.exe";
        var newest = installed;
        (string Tag, string Name, string? Digest)? latest = null;
        foreach (var release in releases.EnumerateArray())
        {
            if (release.GetProperty("draft").GetBoolean()) continue;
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
