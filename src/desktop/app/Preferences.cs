using System.Text.Json;
using System.Text.Json.Serialization;

namespace Notchscribe.Desktop;

internal sealed record RecordingPreset(string Name, string Source, bool Headphones, bool WriteNote, bool Voices);

internal sealed partial class Preferences
{
    internal static readonly string Root = OperatingSystem.IsMacOS()
        ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Library", "Application Support", "Notchscribe Desktop")
        : WindowsPaths.Local().Data;
    internal static readonly string FileName = Path.Combine(Root, "preferences.json");
    internal static string DefaultRecordings => OperatingSystem.IsMacOS()
        ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Movies", "Notchscribe Desktop")
        : WindowsPaths.Local().Recordings;
    public string RecorderName { get; set; } = "";
    public string Language { get; set; } = "en";
    public string Captions { get; set; } = "Italian";
    internal const int DefaultPanelTextSize = 12;
    public int PanelTextSize { get; set; } = DefaultPanelTextSize;
    public int Size { get; set; } = 12;
    public bool Times { get; set; }
    public bool Glass { get; set; } = true;
    public bool Bottom { get; set; } = OperatingSystem.IsWindows();
    public string Theme { get; set; } = "System";
    public bool IncludeBeta { get; set; }
    public bool CheckUpdates { get; set; }
    public bool StopOnEnd { get; set; }
    public bool Voices { get; set; }
    public bool Evening { get; set; }
    public bool Widget { get; set; }
    public string EarlierRecordings { get; set; } = "";
    [JsonIgnore] internal MacMigration? Original;
    public string Recordings { get; set; } = DefaultRecordings;
    public List<RecordingPreset> Presets { get; set; } = [];
    public string Assistant { get; set; } = "";
    public string Executable { get; set; } = "";
    public string ClaudeLauncher { get; set; } = "";
    public string CodexLauncher { get; set; } = "";
    public string Model { get; set; } = "sonnet";
    public string Vault { get; set; } = "";
    public string Destination { get; set; } = "obsidian";
    public string CallsBase { get; set; } = "auto";
    public string Inbox { get; set; } = "";
    public string Pictures { get; set; } = "";
    public string Database { get; set; } = "";
    public string DatabaseName { get; set; } = "";
    public bool NotionDisconnected { get; set; }
    public string Tasks { get; set; } = "";

    [JsonIgnore] internal string Profile = "", Claude = "", Codex = "";
    [JsonIgnore] internal bool Saved;
    internal static Preferences Load(string path)
    {
        byte[] bytes;
        try { bytes = File.ReadAllBytes(path); }
        catch (IOException ex) when (ex is FileNotFoundException or DirectoryNotFoundException && !File.Exists(path + ".previous"))
        { return new(); }
        var result = JsonSerializer.Deserialize<Preferences>(bytes, JsonSerializerOptions.Web)
            ?? throw new InvalidDataException();
        result.Validate();
        result.RememberProfiles();
        result.Saved = true;
        return result;
    }

    internal static async Task<Dictionary<string, string>> Command(object request, int timeout = 45)
    {
        using var stream = new MemoryStream(JsonSerializer.SerializeToUtf8Bytes(request, JsonSerializerOptions.Web));
        var result = await DesktopCore.RunAsync<Dictionary<string, string>>("settings", stream, timeoutSeconds: timeout);
        if (result.TryGetValue("error", out var error)) throw new InvalidOperationException(error);
        return result;
    }

    internal async Task Defaults()
    {
        var info = await Command(new { action = "defaults" });
        Claude = info.GetValueOrDefault("claude", "");
        Codex = info.GetValueOrDefault("codex", "");
        Profile = info.GetValueOrDefault("profile", "");
        if (Profile.Length > 0 && DraftProfile == "") Assistant = "claude";
        if (OperatingSystem.IsMacOS()) Original = MacMigration.Read(info);
        if (Saved)
        {
            RememberLauncher();
            if (Providers.Count == 0) AssistantDiscovery.Discover(this, true);
            return;
        }
        RecorderName = info["name"];
        Tasks = info["tasks"];
        Vault = info["vault"];
        Inbox = info["inbox"];
        Pictures = info["pictures"];
        Destination = info["destination"];
        Database = info["database"];
        DatabaseName = info["databaseName"];
        Model = info["model"];
        if (OperatingSystem.IsMacOS())
        {
            Assistant = info["assistant"];
            Language = info["language"];
            CallsBase = info.GetValueOrDefault("macCallsBase", "auto");
        }
        else
        {
            var launcher = WindowsAssistant.Load(WindowsPaths.Local());
            Assistant = launcher.Provider;
            Executable = launcher.Executable;
            RememberLauncher();
            Language = launcher.Language;
            Database = Environment.GetEnvironmentVariable("NOTCHSCRIBE_NOTION_DATA_SOURCE") ?? Database;
            DatabaseName = Environment.GetEnvironmentVariable("NOTCHSCRIBE_NOTION_NAME") ?? DatabaseName;
        }
        AssistantDiscovery.Discover(this, true);
    }

    void RememberLauncher()
    {
        if (!OperatingSystem.IsWindows()) return;
        if (Assistant == "codex" && CodexLauncher == "") CodexLauncher = Executable;
        if (Assistant is "claude" or "api" && ClaudeLauncher == "") ClaudeLauncher = Executable;
    }

    internal static readonly string[] BuiltInPresets =
        ["Full screen", "Application…", "Window…", "Teams call", "Audio only", "Test (transcript only)"];

    internal void Validate()
    {
        if (DraftProfile == null || ProviderName == null || ConfigFolder == null || Executable == null ||
            RecorderName == null || Tasks == null || Recordings == null || Vault == null || EarlierRecordings == null ||
            DatabaseName == null || Database == null || Inbox == null || Pictures == null || CallsBase == null ||
            ClaudeLauncher == null || CodexLauncher == null)
            throw new InvalidDataException("Incomplete Desktop settings.");
        if (Providers == null || Providers.Any(x => x == null || string.IsNullOrEmpty(x.Id) ||
            x.Kind is not ("claude" or "codex" or "api") || x.Name == null || x.Command == null || x.ConfigFolder == null) ||
            Providers.DistinctBy(x => x.Id).Count() != Providers.Count ||
            (DraftProfile != "" && (Active?.Kind != Assistant || !ProviderProfile.Local(Executable))))
            throw new InvalidDataException("Check your saved provider profiles.");
        if (PanelTextSize is < 11 or > 14 || Size is < 11 or > 16 || Captions is not ("Off" or "English" or "Italian") ||
            Theme is not ("System" or "Light" or "Dark") || Language is not ("it" or "en") ||
            Model is not ("sonnet" or "opus") || Assistant is not ("" or "automatic" or "claude" or "api" or "codex") ||
            Destination is not ("obsidian" or "cartella" or "notion"))
            throw new InvalidDataException("Invalid preference. Check your selections.");
        if (!Path.IsPathFullyQualified(Recordings) || !Path.IsPathFullyQualified(Tasks) || !Path.IsPathFullyQualified(Vault) ||
            File.Exists(Recordings) || File.Exists(Tasks) || File.Exists(Vault))
            throw new InvalidDataException("Choose full paths to folders.");
        if (EarlierRecordings != "" && (!ProviderProfile.Local(EarlierRecordings) ||
            Path.TrimEndingDirectorySeparator(Path.GetFullPath(EarlierRecordings)).Equals(
                Path.TrimEndingDirectorySeparator(Path.GetFullPath(Recordings)), StringComparison.OrdinalIgnoreCase)))
            throw new InvalidDataException("Keep the earlier archive separate from new recordings.");
        foreach (var item in new[] { Inbox, Pictures })
            if (item != "" && (Path.IsPathRooted(item) || item.Split('/', '\\').Any(s => s is ".." or "." or "" || s.Contains(':'))))
                throw new InvalidDataException("Inbox and pictures must be relative folders inside the notes folder.");
        if (Presets == null || Presets.Any(p => p == null || string.IsNullOrWhiteSpace(p.Name) ||
            BuiltInPresets.Contains(p.Name, StringComparer.OrdinalIgnoreCase) || p.Source is not ("Full screen" or "Audio only" or "Application…" or "Window…" or "Teams call")) ||
            Presets.Select(p => p.Name).Distinct(StringComparer.OrdinalIgnoreCase).Count() != Presets.Count)
            throw new InvalidDataException("Choose a unique name and a valid source for every preset.");
        if (OperatingSystem.IsWindows() && new[] { ClaudeLauncher, CodexLauncher }.Any(path => path != "" &&
            (!Path.IsPathFullyQualified(path) || path.StartsWith(@"\\") || !path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))))
            throw new InvalidDataException("Choose a local assistant executable.");
        if (OperatingSystem.IsWindows() && Assistant == "" && (Evening || Presets.Any(x => x.WriteNote)))
            throw new InvalidDataException("Choose an assistant for automatic drafts or evening checks.");
        if (OperatingSystem.IsWindows() && Assistant != "" &&
            (!Path.IsPathFullyQualified(Executable) || !Executable.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)))
            throw new InvalidDataException("Choose an assistant executable.");
    }

    internal void Save(string path)
    {
        Validate();
        // Never rotate unreadable data over a usable backup.
        if (File.Exists(path)) _ = Load(path);
        LocalState.Write(path, this, path + ".previous");
        Saved = true;
        if (!File.Exists(path + ".previous"))
        {
            try { File.Copy(path, path + ".previous"); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { Log("Settings backup unavailable"); }
        }
    }

    internal static Preferences RestorePrevious(string path)
    {
        var previous = Load(path + ".previous");
        if (!previous.Saved) throw new InvalidDataException("No previous settings found.");
        LocalState.Write(path, previous, path + ".unreadable-" + Guid.NewGuid().ToString("N"));
        return previous;
    }

    internal static void Log(string message)
    {
        try
        {
            Directory.CreateDirectory(Root);
            var file = Path.Combine(Root, "desktop.log");
            if (File.Exists(file) && new FileInfo(file).Length > 512_000) File.Move(file, file + ".old", true);
            File.AppendAllText(file, $"{DateTimeOffset.Now:u} {message}{Environment.NewLine}");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }
}
