using System.Diagnostics;
using System.Text.Json;

namespace Notchscribe.Desktop;

internal static class AssistantTools
{
    const string Id = "notchscribe@notchscribe";
    static string Marketplace => OperatingSystem.IsMacOS()
        ? Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "../Resources/plugin"))
        : Path.Combine(AppContext.BaseDirectory, "plugin");
    internal static string Version
    {
        get
        {
            try
            {
                using var manifest = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(Marketplace, "notchscribe", ".claude-plugin", "plugin.json")));
                return manifest.RootElement.GetProperty("version").GetString()!;
            }
            catch { return "Package unavailable"; }
        }
    }

    static async Task<string> Run(ProviderProfile profile, params string[] arguments)
    {
        var launcher = profile.Resolve();
        if (!Path.IsPathFullyQualified(launcher) || !File.Exists(launcher))
            throw new InvalidOperationException("Launcher missing. Check the selected assistant.");
        var start = new ProcessStartInfo(launcher)
        {
            WorkingDirectory = Preferences.Root, CreateNoWindow = true, UseShellExecute = false,
            RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true
        };
        foreach (var arg in arguments) start.ArgumentList.Add(arg);
        foreach (string key in start.Environment.Keys.Where(k => k.StartsWith("NOTCHSCRIBE_", StringComparison.OrdinalIgnoreCase) ||
            k is "ANTHROPIC_API_KEY" or "ANTHROPIC_AUTH_TOKEN" or "OPENAI_API_KEY" or "CLAUDE_CODE_OAUTH_TOKEN").ToArray()) start.Environment.Remove(key);
        profile.ApplyEnvironment(start.Environment);
        if (OperatingSystem.IsMacOS())
            start.Environment["PATH"] = Path.GetDirectoryName(launcher) + ":/opt/homebrew/bin:/usr/local/bin:" + start.Environment["PATH"];
        using var task = Process.Start(start) ?? throw new InvalidOperationException("Launcher unavailable.");
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(120));
        try
        {
            task.StandardInput.Close();
            var output = task.StandardOutput.ReadToEndAsync(limit.Token);
            var errors = task.StandardError.BaseStream.CopyToAsync(Stream.Null, limit.Token);
            await Task.WhenAll(output, errors, task.WaitForExitAsync(limit.Token));
            if (task.ExitCode != 0) throw new InvalidOperationException("Assistant command failed. Check sign-in and CLI version.");
            return await output;
        }
        finally { if (!task.HasExited) task.Kill(true); }
    }

    internal static async Task<string> Status(ProviderProfile profile)
    {
        if (profile.Kind == "codex")
        {
            await Run(profile, "login", "status");
            return "Signed in";
        }
        var result = await Run(profile, "auth", "status");
        using var json = JsonDocument.Parse(result);
        var root = json.RootElement;
        if (!root.TryGetProperty("loggedIn", out var login) || login.ValueKind != JsonValueKind.True)
            return "Signed out";
        return root.TryGetProperty("email", out var address) && address.GetString() is { Length: > 0 } email
            ? "Signed in · " + email : "Signed in";
    }

    internal static async Task<string> Skills(ProviderProfile profile, string action)
    {
        bool codex = profile.Kind == "codex";
        _ = profile.Resolve();
        if (action == "check")
        {
            if (codex)
            {
                var home = profile.Folder.Length > 0 ? profile.Folder :
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".codex");
                var config = Path.Combine(home, "config.toml");
                bool enabled = false;
                if (File.Exists(config))
                {
                    bool section = false;
                    foreach (var raw in File.ReadLines(config))
                    {
                        var line = raw.Trim();
                        if (line.StartsWith('['))
                        {
                            section = line == $"[plugins.\"{Id}\"]";
                            enabled |= section;
                        }
                        if (section && line.Replace(" ", "").StartsWith("enabled=false")) enabled = false;
                    }
                }
                var cache = Path.Combine(home, "plugins", "cache", "notchscribe", "notchscribe");
                var latest = enabled && Directory.Exists(cache) ? Directory.EnumerateDirectories(cache)
                    .Where(d => File.Exists(Path.Combine(d, "skills", "note", "SKILL.md")) &&
                                File.Exists(Path.Combine(d, "skills", "tasks", "SKILL.md")))
                    .OrderByDescending(Directory.GetLastWriteTimeUtc).FirstOrDefault() : null;
                if (latest == null) return "Not installed or disabled.";
                var status = "Installed · " + Path.GetFileName(latest);
                return File.Exists(Path.Combine(latest, "skills", "meetings", "SKILL.md"))
                    ? status : status + " · update for meeting search";
            }
            using var plugins = JsonDocument.Parse(await Run(profile, "plugin", "list", "--json"));
            foreach (var item in plugins.RootElement.EnumerateArray())
                if (item.GetProperty("id").GetString() == Id &&
                    (!item.TryGetProperty("enabled", out var on) || on.GetBoolean()))
                    return "Installed · " + item.GetProperty("version").GetString();
            return "Not installed or disabled.";
        }
        async Task Unregister()
        {
            try { await Run(profile, "plugin", "marketplace", "remove", "notchscribe"); }
            catch (InvalidOperationException) { /* The marketplace may not be registered yet. */ }
        }
        if (action == "remove")
        {
            await Run(profile, "plugin", codex ? "remove" : "uninstall", Id);
            await Unregister();
            return "Removed.";
        }
        if (!Directory.Exists(Marketplace)) throw new InvalidOperationException("This build has no bundled skills.");
        if (Version == "Package unavailable" || !new[] { "meetings", "note", "tasks" }.All(name =>
            File.Exists(Path.Combine(Marketplace, "notchscribe", "skills", name, "SKILL.md")))) throw new InvalidOperationException("The bundled package is incomplete.");
        await Unregister();
        await Run(profile, "plugin", "marketplace", "add", Marketplace);
        await Run(profile, "plugin", codex ? "add" : "install", Id);
        if (!codex)
        {
            await Run(profile, "plugin", "update", Id);
            await Run(profile, "plugin", "enable", Id);
        }
        var installed = await Skills(profile, "check");
        if (installed != "Installed · " + Version) throw new InvalidOperationException("Could not verify the installed skill version. Check the launcher and try again.");
        return installed;
    }
}
