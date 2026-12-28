using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Platform.Storage;

namespace Notchscribe.Desktop;

// Keep the launcher separate from the vault. A project or recording cannot
// select the process that will receive a prompt.
internal sealed record WindowsAssistant(string Provider = "", string Executable = "", string Language = "en")
{
    internal string Title => Provider switch
    {
        "claude" => "Claude Code · " + Path.GetFileName(Executable),
        "codex" => "Codex · " + Path.GetFileName(Executable),
        _ => ""
    };

    static string Config(WindowsPaths paths) => Path.Combine(paths.Data, "assistant.json");
    internal static WindowsAssistant Load(WindowsPaths paths)
    {
        try
        {
            var value = JsonSerializer.Deserialize<WindowsAssistant>(File.ReadAllText(Config(paths)), JsonSerializerOptions.Web);
            if (value is { Language: "it" or "en" } &&
                (value.Provider == "" || (value.Title != "" && Path.IsPathFullyQualified(value.Executable)
                    && value.Executable.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)))) return value;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException or ArgumentException) { }
        return new();
    }

    internal void Save(WindowsPaths paths)
    {
        Directory.CreateDirectory(paths.Data);
        var temp = Config(paths) + "." + Guid.NewGuid().ToString("N");
        try
        {
            File.WriteAllText(temp, JsonSerializer.Serialize(this, JsonSerializerOptions.Web));
            File.Move(temp, Config(paths), true);
        }
        finally { File.Delete(temp); }
    }
}

public partial class PanelView
{
    internal void ConfigureAssistant(WindowsReviewService service)
    {
        AgentSettings.IsVisible = true;
        void Show()
        {
            var selected = service.Assistant;
            AgentChoice.Content = selected.Title == "" ? "Choose assistant…" : selected.Provider == "claude" ? "Claude Code" : "Codex";
            AgentLanguage.Content = selected.Language == "it" ? "Italian" : "English";
            AgentStatus.Text = selected.Title == "" ? "Choose a trusted, signed-in CLI to generate notes." :
                File.Exists(selected.Executable) ? selected.Executable : "Launcher missing. Select it again to use the assistant.";
        }
        void Apply(WindowsAssistant value)
        {
            if (Busy || Recording.IsCapturing) { AgentStatus.Text = "Wait for the current operation to finish."; return; }
            try { service.Configure(value); Show(); }
            catch { AgentStatus.Text = "Could not save your preferences. Check access to local app data."; }
        }
        async void Choose(string provider)
        {
            if (pickingFile || TopLevel.GetTopLevel(this) is not { } top) return;
            try
            {
                pickingFile = true;
                Recording.Activate(false);
                var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
                {
                    Title = provider == "claude" ? "Select Claude Code or your trusted profile launcher" : "Select Codex CLI",
                    FileTypeFilter = [new FilePickerFileType("Windows executable") { Patterns = ["*.exe"] }]
                });
                if (files.FirstOrDefault()?.TryGetLocalPath() is not { } path) return;
                if (!Path.IsPathFullyQualified(path) || !path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) || !File.Exists(path))
                { AgentStatus.Text = "Select a local .exe launcher."; return; }
                Apply(new(provider, path, service.Assistant.Language));
            }
            catch { AgentStatus.Text = "Cannot open the selected launcher."; }
            finally { pickingFile = false; if (Recording.IsVisible) Recording.Activate(true); }
        }
        AgentChoice.Click += (_, _) => Choices.Show(AgentChoice, [
            ("Claude Code or profile…", () => Choose("claude")),
            ("Codex CLI…", () => Choose("codex")),
            ("Off", () => Apply(new(Language: service.Assistant.Language)))]);
        AgentLanguage.Click += (_, _) => Choices.Show(AgentLanguage, [
            ("English", () => Apply(service.Assistant with { Language = "en" })),
            ("Italian", () => Apply(service.Assistant with { Language = "it" }))]);
        Show();
    }
}
