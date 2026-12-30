namespace Notchscribe.Desktop;

// Discovery only suggests local binaries. It never runs one or replaces a user's
// selection. In particular, a missing custom profile is not a request for Claude.
internal static class AssistantDiscovery
{
    internal static string Find(string kind, IEnumerable<string> directories)
    {
        if (kind is not ("claude" or "codex")) return "";
        foreach (var path in directories)
        {
            var dir = path.Trim().Trim('"');
            if (dir.Length == 0 || !Path.IsPathFullyQualified(dir) || dir.StartsWith(@"\\") || dir.StartsWith("//")) continue;
            var file = Path.Combine(dir, kind + ".exe");
            if (File.Exists(file)) return file;
        }
        return "";
    }

    internal static string DetectWindows(string kind)
    {
        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string npm = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "npm", "node_modules");
        string[] places = [
            Path.Combine(home, ".local", "bin"), Path.Combine(home, ".cargo", "bin"),
            Path.Combine(local, "Microsoft", "WinGet", "Links"), Path.Combine(local, "Programs", kind),
            Path.Combine(npm, "@anthropic-ai", "claude-code", "node_modules", "@anthropic-ai", "claude-code-win32-x64"),
            Path.Combine(npm, "@openai", "codex", "node_modules", "@openai", "codex-win32-x64", "vendor", "x86_64-pc-windows-msvc", "codex"),
            Path.Combine(npm, "@openai", "codex", "vendor", "x86_64-pc-windows-msvc", "codex")
        ];
        return Find(kind, places.Concat((Environment.GetEnvironmentVariable("PATH") ?? "").Split(';')));
    }

    internal static string Selected(Preferences p, string kind)
    {
        if (OperatingSystem.IsMacOS()) return kind == "codex" ? p.Codex : p.Claude;
        string selected = kind == "codex" ? p.CodexLauncher : p.ClaudeLauncher;
        if (selected.Length > 0) return selected;
        return p.Assistant == kind || (kind == "claude" && p.Assistant == "api") ? p.Executable : "";
    }
}
