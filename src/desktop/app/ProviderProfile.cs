namespace Notchscribe.Desktop;

// A provider is an account, not just a CLI family. Two accounts can share a binary.
internal sealed class ProviderProfile
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string Kind { get; set; } = "claude";
    public string Name { get; set; } = "";
    public string Command { get; set; } = "";
    public string ConfigFolder { get; set; } = "";

    internal string Family => Kind == "codex" ? "codex" : "claude";
    internal string Title => Kind switch { "codex" => "Codex", "api" => "Claude API", _ => "Claude Code" };
    internal string Variable => Family == "codex" ? "CODEX_HOME" : "CLAUDE_CONFIG_DIR";
    internal string Key => string.Join("\n", Id, Kind, Command, ConfigFolder);

    internal static string Expand(string path)
    {
        if (path.StartsWith("~/") || path.StartsWith(@"~\"))
            path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), path[2..]);
        return path;
    }

    internal static bool Local(string path) => path.Length > 0 && !path.Any(char.IsControl) &&
        !path.StartsWith(@"\\") && !path.StartsWith("//") && Path.IsPathFullyQualified(path);

    internal static bool Runnable(string path)
    {
        if (!Local(path) || !File.Exists(path)) return false;
        if (OperatingSystem.IsWindows()) return path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase);
        try { return (File.GetUnixFileMode(path) & (UnixFileMode.UserExecute | UnixFileMode.GroupExecute | UnixFileMode.OtherExecute)) != 0; }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { return false; }
    }

    // Recognize a literal export in a small user-owned wrapper. Never source the script,
    // expand shell expressions, inspect account files or use guessed paths to launch a CLI.
    internal string LauncherFolder()
    {
        if (!OperatingSystem.IsMacOS()) return "";
        var file = Expand(Command);
        if (!Local(file) && Path.GetFileName(file) == file && file.StartsWith(Family + "-"))
            file = AssistantDiscovery.ResolveName(file);
        var bin = Expand("~/.local/bin");
        if (Path.GetDirectoryName(file) != bin || !Path.GetFileName(file).StartsWith(Family + "-")) return "";
        try
        {
            var info = new FileInfo(file);
            if (!info.Exists || info.LinkTarget != null || info.Length is < 2 or > 16384) return "";
            var lines = File.ReadAllLines(file);
            if (lines.Length == 0 || !lines[0].StartsWith("#!")) return "";
            var prefix = "export " + Variable + "=\"$HOME/";
            var assignment = lines.FirstOrDefault(x => x.StartsWith(prefix) && x.EndsWith('"'));
            if (assignment == null) return "";
            string directory = assignment[prefix.Length..^1];
            if (directory is "" or "." or ".." || !directory.All(c => char.IsLetterOrDigit(c) || c is '.' or '-' or '_')) return "";
            return "~/" + directory;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { return ""; }
    }

    internal string Folder => Expand(ConfigFolder);
    internal string Resolve()
    {
        string file = Expand(Command);
        if (!Local(file) && file.Length > 0 && Path.GetFileName(file) == file)
            file = AssistantDiscovery.ResolveName(file);
        if (!Runnable(file)) throw new InvalidDataException("Choose a local executable for " + Name + ".");
        if (Folder != "" && (!Local(Folder) || !Directory.Exists(Folder)))
            throw new InvalidDataException("Choose an existing config folder for " + Name + ".");
        if (Folder != "" && LauncherFolder() is { Length: > 0 } own &&
            Path.TrimEndingDirectorySeparator(Path.GetFullPath(Folder)) != Expand(own))
            throw new InvalidDataException(Name + " sets " + own + ". Clear the folder or choose a different command.");
        return Path.GetFullPath(file);
    }

    internal void ApplyEnvironment(IDictionary<string, string?> env)
    {
        env.Remove("CODEX_HOME");
        env.Remove("CLAUDE_CONFIG_DIR");
        if (Folder != "") env[Variable] = Folder;
    }
}

internal sealed partial class Preferences
{
    public List<ProviderProfile> Providers { get; set; } = [];
    public string DraftProfile { get; set; } = "";
    public string ConfigFolder { get; set; } = "";
    public string ProviderName { get; set; } = "";
    internal ProviderProfile? Active => Providers.FirstOrDefault(x => x.Id == DraftProfile);

    internal void ChooseProvider(ProviderProfile profile)
    {
        var file = profile.Resolve();
        DraftProfile = profile.Id;
        Assistant = profile.Kind;
        ProviderName = profile.Name;
        Executable = file;
        ConfigFolder = profile.Folder;
        if (profile.Family == "codex") CodexLauncher = file;
        else ClaudeLauncher = file;
    }

    internal void DefaultMode(string mode)
    {
        Assistant = mode;
        DraftProfile = Executable = ConfigFolder = ProviderName = "";
    }

    readonly HashSet<string> unchangedProfiles = [];
    internal void RememberProfiles() => unchangedProfiles.UnionWith(Providers.Select(x => x.Key));

    internal void PrepareProviders()
    {
        if (Providers.Any(x => string.IsNullOrWhiteSpace(x.Name) || x.Name.Any(char.IsControl)) ||
            Providers.DistinctBy(x => x.Name, StringComparer.OrdinalIgnoreCase).Count() != Providers.Count)
            throw new InvalidDataException("Give each provider a different display name.");
        foreach (var item in Providers)
        {
            // A disconnected, unedited account must not block unrelated settings.
            if (item != Active && unchangedProfiles.Contains(item.Key)) continue;
            item.Command = item.Resolve();
        }
        if (DraftProfile.Length > 0)
            ChooseProvider(Active ?? throw new InvalidDataException("Choose a provider for drafts."));
    }
}
