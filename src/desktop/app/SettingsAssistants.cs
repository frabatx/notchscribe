using Avalonia.Controls;
using Avalonia.Platform.Storage;

namespace Notchscribe.Desktop;

public partial class SettingsWindow
{
    readonly Dictionary<string, string> detected = [];
    sealed record AgentOption(TextBlock Path, TextBlock Result, StackPanel Actions, CheckBox Install, Button? Use);
    readonly Dictionary<string, AgentOption> agents = [];
    readonly Dictionary<string, (TextBlock Path, Button Use)> draftOptions = [];
    Button installSelected = null!;
    readonly TextBlock selected = Label("", true);

    string AgentName(string kind) => kind switch
    {
        "codex" => "Codex", "api" => "Claude API", "automatic" => "Automatic",
        "claude" when p.Profile.Length > 0 => p.Profile, "claude" => "Claude Code", _ => "Off"
    };
    string AssistantName => AgentName(p.Assistant);
    string AgentPath(string kind) => AssistantDiscovery.Selected(p, kind);

    void SelectLauncher(string kind, string file, bool drafts)
    {
        if (kind == "codex") p.CodexLauncher = file;
        else p.ClaudeLauncher = file;
        if (drafts)
        {
            p.Assistant = kind;
            p.Executable = file;
            selected.Text = AssistantName + " · " + file;
        }
        string agent = kind == "api" ? "claude" : kind;
        detected[agent] = file;
        draftOptions[agent].Path.Text = file;
        draftOptions[agent].Use.IsVisible = true;
        RefreshSkills();
    }

    async Task BrowseLauncher(string kind, bool drafts)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new() { Title = "Choose a trusted launcher",
            FileTypeFilter = [new FilePickerFileType("Windows executable") { Patterns = ["*.exe"] }] });
        if (files.FirstOrDefault()?.TryGetLocalPath() is not { } path) return;
        if (!path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) || !File.Exists(path) || path.StartsWith(@"\\"))
            throw new InvalidDataException("Choose a local executable.");
        SelectLauncher(kind, path, drafts);
    }

    void Assistant()
    {
        if (OperatingSystem.IsMacOS())
        {
            var kinds = new Dictionary<string, string> { ["Automatic"] = "automatic", ["Claude Code"] = "claude",
                ["Claude API"] = "api", ["Codex"] = "codex" };
            Group("Meeting notes", Row("Assistant", p.Profile.Length > 0 ? Label(p.Profile) :
                    Pick(kinds.FirstOrDefault(x => x.Value == p.Assistant).Key ?? "Automatic", kinds.Keys.ToArray(), v => p.Assistant = kinds[v])),
                Label(p.Profile.Length > 0 ? "This Mac uses a dedicated launcher. No fallback." : "Automatic tries Claude first, then Codex.", true),
                ActionButton("Check sign-in", async () => Message.Text = (await Preferences.Command(new { action = "status" }, 70))["message"]));
            Group("Detected launchers", AgentKinds.Select(kind => Row(AgentName(kind),
                Label(AgentPath(kind).Length > 0 ? AgentPath(kind) : "Not found", true))).ToArray());
        }
        else
        {
            selected.Text = p.Assistant == "" ? "Off" : AssistantName + " · " + p.Executable;
            Group("Meeting notes", selected, Line(
                ActionButton("Check sign-in", async () => Message.Text = await AssistantTools.Status(p)),
                ButtonFor("Off", () => { p.Assistant = p.Executable = ""; selected.Text = "Off"; })),
                Label("Check the full path before using a launcher. Choose your profile’s executable if you have several accounts.", true));
            foreach (var kind in AgentKinds)
            {
                string saved = AgentPath(kind);
                string file = saved.Length > 0 ? saved : AssistantDiscovery.DetectWindows(kind);
                detected[kind] = file;
                var use = ButtonFor("Use for drafts", () => SelectLauncher(kind, detected[kind], true));
                var label = Label(file == "" ? "Not found" : file, true);
                draftOptions[kind] = (label, use);
                use.IsVisible = file != "" && File.Exists(file);
                Group(AgentName(kind), label,
                    Line(use, ActionButton("Choose…", () => BrowseLauncher(kind, true))));
            }
        }
        var model = Row("Note model", Pick(p.Model == "opus" ? "Opus" : "Sonnet", ["Sonnet", "Opus"], v => p.Model = v.ToLowerInvariant()));
        if (OperatingSystem.IsMacOS()) Group("Claude", model);
        else Group("Claude", model, ActionButton("Choose API launcher…", () => BrowseLauncher("api", true)));
        if (p.Profile.Length == 0) Group("Anthropic API key", Credential("api"));
    }

    void RefreshSkills()
    {
        installSelected.IsVisible = Guided && AgentKinds.Any(kind => AgentPath(kind).Length > 0);
        foreach (var (kind, fields) in agents)
        {
            var chosen = AgentPath(kind);
            var candidate = detected.GetValueOrDefault(kind, "");
            string path = chosen.Length > 0 ? chosen : candidate;
            if (fields.Path.Text != path)
            {
                fields.Result.Text = "";
                fields.Install.IsChecked = false;
            }
            fields.Path.Text = path.Length > 0 ? path : "Launcher not found";
            fields.Actions.IsVisible = chosen.Length > 0 && !Guided;
            fields.Install.IsVisible = Guided && chosen.Length > 0;
            if (fields.Use != null) fields.Use.IsVisible = candidate.Length > 0 && chosen == "" && File.Exists(candidate);
        }
    }

    async Task InstallSelected()
    {
        int ok = 0, failed = 0;
        foreach (var (kind, option) in agents.Where(pair => pair.Value.Install.IsChecked == true))
        {
            option.Result.Text = "Installing…";
            try
            {
                option.Result.Text = await AssistantTools.Skills(p, kind, "install");
                option.Install.IsChecked = false;
                ok++;
            }
            catch (Exception ex)
            {
                option.Result.Text = ex is InvalidOperationException ? ex.Message : "Installation failed. Check this launcher.";
                failed++;
            }
        }
        Message.Text = ok + failed == 0 ? "Select an assistant first." : $"{ok} verified · {failed} failed";
    }

    void Skills()
    {
        Group("Notchscribe · " + AssistantTools.Version, Label("Install meetings, note and tasks together. Confirmed changes apply immediately. Restart the assistant session afterwards.", true));
        foreach (var kind in AgentKinds)
        {
            var path = Label("", true);
            var state = Label("", true);
            async Task Command(string operation)
            {
                state.Text = "";
                state.Text = await AssistantTools.Skills(p, kind, operation);
            }
            var actions = Line(ActionButton("Check", () => Command("check")),
                Confirm("Install / update", () => Command("install")), Confirm("Remove", () => Command("remove")));
            var install = Toggle("Install or update skills", false, _ => { });
            Button? use = null;
            var choose = new StackPanel { Spacing = 5 };
            if (OperatingSystem.IsWindows())
            {
                var candidate = detected[kind];
                use = ButtonFor("Use detected", () => SelectLauncher(kind, candidate, false));
                use.IsVisible = candidate != "" && AgentPath(kind) == "" && File.Exists(candidate);
                choose.Children.Add(Line(use, ActionButton("Choose…", () => BrowseLauncher(kind, false))));
            }
            agents[kind] = new(path, state, actions, install, use);
            Group(AgentName(kind), path, choose, actions, install, state);
        }
        installSelected = Confirm("Install selected", InstallSelected);
        pages[^1].Children.Add(installSelected);
        RefreshSkills();
    }
}
