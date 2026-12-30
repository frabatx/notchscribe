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

    static IEnumerable<string> Locations()
    {
        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (OperatingSystem.IsMacOS())
            return [Path.Combine(home, ".local", "bin"), "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"];
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string npm = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "npm", "node_modules");
        string[] places = [
            Path.Combine(home, ".local", "bin"), Path.Combine(home, ".cargo", "bin"),
            Path.Combine(local, "Microsoft", "WinGet", "Links"), Path.Combine(local, "Programs", "claude"), Path.Combine(local, "Programs", "codex"),
            Path.Combine(npm, "@anthropic-ai", "claude-code", "node_modules", "@anthropic-ai", "claude-code-win32-x64"),
            Path.Combine(npm, "@openai", "codex", "node_modules", "@openai", "codex-win32-x64", "vendor", "x86_64-pc-windows-msvc", "codex"),
            Path.Combine(npm, "@openai", "codex", "vendor", "x86_64-pc-windows-msvc", "codex")
        ];
        return places.Concat((Environment.GetEnvironmentVariable("PATH") ?? "").Split(';'))
            .Select(s => s.Trim().Trim('"')).Where(ProviderProfile.Local).Distinct(StringComparer.OrdinalIgnoreCase);
    }

    internal static string ResolveName(string name)
    {
        if (OperatingSystem.IsWindows() && name is ("claude" or "codex")) return Find(name, Locations());
        if (OperatingSystem.IsWindows() && !name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) name += ".exe";
        return Locations().Select(dir => Path.Combine(dir, name)).FirstOrDefault(ProviderProfile.Runnable) ?? "";
    }

    internal static string Unique(Preferences p, string name)
    {
        var label = name;
        for (int i = 2; p.Providers.Any(x => x.Name.Equals(label, StringComparison.OrdinalIgnoreCase)); i++)
            label = name + " " + i;
        return label;
    }

    internal static void Discover(Preferences p, bool migrate)
    {
        ProviderProfile? Add(string kind, string file)
        {
            if (file == "") return null;
            var found = p.Providers.FirstOrDefault(x => x.Kind == kind && x.Command == file);
            if (found != null) return found;
            var item = new ProviderProfile { Kind = kind, Command = file };
            string binary = Path.GetFileNameWithoutExtension(file);
            item.Name = Unique(p, binary == item.Family ? item.Title : binary);
            p.Providers.Add(item);
            return item;
        }
        var claude = p.ClaudeLauncher != "" ? p.ClaudeLauncher : p.Claude;
        var codex = p.CodexLauncher != "" ? p.CodexLauncher : p.Codex;
        if (migrate && p.Assistant is ("claude" or "codex" or "api"))
        {
            var active = Add(p.Assistant, p.Executable != "" ? p.Executable : p.Assistant == "codex" ? codex : claude);
            if (active != null) p.DraftProfile = active.Id;
        }
        // Keep the Mac's dedicated launcher alongside the standard installation.
        Add("claude", p.Claude);
        Add("claude", claude);

        foreach (var kind in new[] { "claude", "codex" })
        {
            if (kind == "codex") Add(kind, codex);
            if (kind != "codex" || codex == "") Add(kind, ResolveName(kind));
            // A prefixed binary can be an internal helper. Only suggest unregistered
            // aliases with a matching account folder. Other commands can be added manually.
            var dir = Locations().First();
            try
            {
                if (Directory.Exists(dir))
                    foreach (var path in Directory.EnumerateFiles(dir, kind + "-*").Where(ProviderProfile.Runnable).Order())
                        if (Directory.Exists(ProviderProfile.Expand("~/." + Path.GetFileNameWithoutExtension(path))))
                            Add(kind, path);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        }
    }
}
