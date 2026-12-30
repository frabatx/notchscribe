using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Platform.Storage;
using System.Diagnostics;

namespace Notchscribe.Desktop;

public partial class SettingsWindow
{
    internal CheckBox Glass = null!, AtBottom = null!;
    internal TextBox NameField = null!;
    static readonly string[] Languages = ["English", "Italian"];
    static readonly string[] Sources = OperatingSystem.IsMacOS()
        ? ["Full screen", "Application…", "Window…", "Teams call", "Audio only"]
        : WindowsTarget.Supported ? ["Full screen", "Application…", "Window…", "Audio only"] : ["Full screen", "Audio only"];
    static readonly string[] Destinations = ["Obsidian", "Markdown folder", "Notion"];
    static string Destination(string name) => name switch { "Notion" => "notion", "Markdown folder" => "cartella", _ => "obsidian" };
    static string Place(string value) => value switch { "notion" => "Notion", "cartella" => "Markdown folder", _ => "Obsidian" };

    static Button TextSize(int current, int maximum, Action<int> change)
    {
        const int minimum = 11;
        var labels = Enumerable.Range(minimum, maximum - minimum + 1).Select(i => $"{i} pt").ToArray();
        return Pick($"{current} pt", labels, label => change(minimum + Array.IndexOf(labels, label)));
    }

    void General()
    {
        NameField = Input(p.RecorderName, value => p.RecorderName = value);
        Group("Profile", Row("Your name", NameField),
            Row("Notes language", Pick(p.Language == "it" ? "Italian" : "English", Languages, value => p.Language = value == "Italian" ? "it" : "en")));
        Glass = Toggle("Glass background", p.Glass, value => p.Glass = value);
        AtBottom = Toggle("Open at the bottom right", p.Bottom, value => p.Bottom = value);
        var appearance = Pick(p.Theme, ["System", "Light", "Dark"], value => p.Theme = value);
        Group("Panel", Row("Appearance", appearance),
            Row("Text size", TextSize(p.PanelTextSize, 14, value => p.PanelTextSize = value)),
            Glass, AtBottom);
        Group("Updates", Toggle("Check for desktop releases daily", p.CheckUpdates, value => p.CheckUpdates = value),
            Line(ActionButton("Check now", async () => Message.Text = await DesktopUpdates.Check()),
                ActionButton("Download verified update", async () => Message.Text = await DesktopUpdates.Download())));
        Group("Advanced", Line(ButtonFor("Settings folder", () => OpenPath(Preferences.Root)),
            ButtonFor("App log", () => OpenPath(Path.Combine(Preferences.Root, "desktop.log"))),
            Confirm("Reload settings", () =>
            {
                var current = Preferences.Load(Preferences.FileName);
                if (!current.Saved) throw new InvalidOperationException("Save settings first.");
                if (busy()) throw new InvalidOperationException("Finish recording or processing first.");
                apply(current); working = false; Close(); return Task.CompletedTask;
            })));
    }

    void OpenPath(string path)
    {
        try
        {
            if (!File.Exists(path) && !Directory.Exists(path)) { Message.Text = "No file yet."; return; }
            Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
        }
        catch (Exception ex) { Error(ex); }
    }

    void Recording()
    {
        Group("Capture", Folder("Recordings", p.Recordings, value => p.Recordings = value),
            Toggle("Stop when the call ends", p.StopOnEnd, value => p.StopOnEnd = value),
            Label("A 10-second countdown lets you keep recording.", true));
        var list = new StackPanel { Spacing = 8 };
        void Show()
        {
            list.Children.Clear();
            foreach (var preset in p.Presets.ToArray())
            {
                int i = list.Children.Count;
                var name = Input(preset.Name, value => p.Presets[i] = p.Presets[i] with { Name = value });
                var type = Pick(preset.Source, Sources, value => p.Presets[i] = p.Presets[i] with { Source = value });
                var editor = new StackPanel { Spacing = 7 };
                editor.Children.Add(Row("Name", Fill(name, ButtonFor("Delete", () => { p.Presets.RemoveAt(i); Show(); }))));
                editor.Children.Add(Row("Source", type));
                editor.Children.Add(Toggle("I use headphones", preset.Headphones, v => p.Presets[i] = p.Presets[i] with { Headphones = v }));
                editor.Children.Add(Toggle("Ask to recognize voices", preset.Voices, v => p.Presets[i] = p.Presets[i] with { Voices = v }));
                editor.Children.Add(Toggle("Send transcript to the assistant for a draft", preset.WriteNote,
                    v => p.Presets[i] = p.Presets[i] with { WriteNote = v }));
                editor.Children.Add(new Border { Classes = { "rule" } });
                list.Children.Add(editor);
            }
        }
        Show();
        Group("Custom presets", Label("Choose a saved preset in Record → Share. Notes always need approval.", true), list,
            ButtonFor("+ New preset", () =>
            {
                int n = 1;
                while (p.Presets.Any(item => item.Name == $"Preset {n}")) n++;
                p.Presets.Add(new($"Preset {n}", "Audio only", true, false, false)); Show();
                Avalonia.Threading.Dispatcher.UIThread.Post(Scroll.ScrollToEnd);
            }));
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
        }
        else
        {
            string Launcher() => new WindowsAssistant(p.Assistant, p.Executable, p.Language).Title;
            var path = Label(Launcher() is { Length: > 0 } label ? label : "Off", true);
            ToolTip.SetTip(path, p.Executable);
            async Task Choose(string key)
            {
                var files = await StorageProvider.OpenFilePickerAsync(new() { Title = "Choose a trusted launcher",
                    FileTypeFilter = [new FilePickerFileType("Windows executable") { Patterns = ["*.exe"] }] });
                if (files.FirstOrDefault()?.TryGetLocalPath() is not { } selected) return;
                if (!selected.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) || !File.Exists(selected))
                    throw new InvalidDataException("Choose a local executable.");
                p.Executable = selected; p.Assistant = key; path.Text = Launcher(); ToolTip.SetTip(path, selected);
            }
            Group("Signed-in launcher", Line(ActionButton("Claude Code…", () => Choose("claude")),
                ActionButton("Codex…", () => Choose("codex")), ActionButton("Claude API…", () => Choose("api")),
                ButtonFor("Off", () => { p.Assistant = p.Executable = ""; path.Text = "Off"; ToolTip.SetTip(path, null); })),
                path, ActionButton("Check launcher", async () => Message.Text = await AssistantTools.Status(p)));
        }
        Group("Claude", Row("Note model", Pick(p.Model == "opus" ? "Opus" : "Sonnet", ["Sonnet", "Opus"], v => p.Model = v.ToLowerInvariant())));
        if (p.Profile.Length == 0) Group("Anthropic API key", Credential("api"));
    }

    void Skills()
    {
        Group("Notchscribe · " + AssistantTools.Version, Label("Search past calls, draft notes and review tasks.", true));
        foreach (var kind in new[] { "claude", "codex" })
        {
            var state = Label("Check the installed version or install the bundled skills.", true);
            async Task Command(string operation) => state.Text = await AssistantTools.Skills(p, kind, operation);
            Group(kind == "claude" ? (p.Profile.Length > 0 ? p.Profile : "Claude Code") : "Codex", state,
                Line(ActionButton("Check", () => Command("check")), Confirm("Install / update", () => Command("install")),
                    Confirm("Remove", () => Command("remove"))));
        }
        Group("Changes", Label("Confirmed actions apply immediately to the selected assistant.", true));
    }

    void Voices()
    {
        Group("Live captions", Row("Language", Pick(p.Captions, ["Italian", "English", "Off"], v => p.Captions = v)),
            Row("Text size", TextSize(p.Size, 16, value => p.Size = value)),
            Toggle("Show timestamps", p.Times, v => p.Times = v));
        Group("Voice library", Toggle("Ask to recognize voices for new calls", p.Voices, v => p.Voices = v),
            Label("Voiceprints stay on this device. Confirm permission for each call.", true),
            ButtonFor("Manage people & voices", () => navigate(3)));
    }

    string from = "obsidian", sourceFolder = "";
    string TransferTarget => string.Join("\n", p.Destination, p.Vault, p.Inbox, p.Pictures, p.Database, p.Language);
    string? savedTarget;
    string? counted;
    async Task Transfer(bool copy)
    {
        if (!p.Saved || savedTarget != TransferTarget)
            throw new InvalidOperationException("Save your destination first, then reopen Notes.");
        var signature = from + "\n" + sourceFolder;
        if (copy && counted != signature) throw new InvalidOperationException("Count the calls first.");
        counted = null;
        var reply = await Preferences.Command(new { action = copy ? "transfer" : "count", source = from,
            folder = sourceFolder, token = Credentials.Read("notion") }, 1800);
        if (!copy) counted = signature;
        Message.Text = reply["message"];
    }

    void Notes()
    {
        savedTarget = TransferTarget;
        var remote = Label("Notion loads project names when a draft opens. Only Save publishes a note.", true);
        remote.IsVisible = p.Destination == "notion";
        var callsBase = Confirm("Create Calls.base", async () =>
        {
            if (!p.Saved || p.Destination != "obsidian" || savedTarget != TransferTarget)
                throw new InvalidOperationException("Save your Obsidian vault first, then reopen Notes.");
            Message.Text = (await Preferences.Command(new { action = "callsBase", folder = p.Vault }))["message"];
        });
        callsBase.IsVisible = p.Destination == "obsidian";
        var destination = Pick(Place(p.Destination), Destinations, v =>
        {
            p.Destination = Destination(v);
            remote.IsVisible = p.Destination == "notion";
            callsBase.IsVisible = p.Destination == "obsidian";
        });
        Group("Default destination", Row("Save to", destination), remote,
            Folder("Notes folder", p.Vault, v => p.Vault = v),
            Row("No project", Input(p.Inbox, v => p.Inbox = v, "Meetings inbox")),
            Row("Pictures", Input(p.Pictures, v => p.Pictures = v, "Attachments")), callsBase);
        databaseLabel.Text = p.DatabaseName.Length > 0 ? p.DatabaseName : "Choose database…";
        var database = ChoiceButton(databaseLabel);
        database.Click += async (_, _) =>
        {
            if (databases.Count == 0) await Run(() => Databases(false, ""));
            if (databases.Count == 0) return;
            Choices.Show(database, databases.Select(kv => (kv.Value, (Action)(() =>
            {
                p.Database = kv.Key; p.DatabaseName = kv.Value; databaseLabel.Text = kv.Value;
                p.NotionDisconnected = false;
            }))));
        };
        Group("Notion", Credential("notion"), Row("Database", database),
            Line(ActionButton("Check properties", () => Schema("schema")), Confirm("Add missing properties", () => Schema("prepare"))),
            Confirm("Create call views", () => Schema("callViews")));
        var origin = Folder("Source folder", "", v => sourceFolder = v);
        Group("Bring in calls", Label("Copy into the saved destination. Save any destination changes first. Originals stay in place.", true),
            Row("From", Pick("Obsidian", Destinations, v =>
            {
                from = Destination(v);
                origin.IsVisible = from != "notion";
            })), origin,
            Line(ActionButton("Count calls", () => Transfer(false)), Confirm("Copy calls", () => Transfer(true))));
    }

    void Board()
    {
        Group("Tasks", Folder("Tasks folder", p.Tasks, v => p.Tasks = v),
            ButtonFor("Open Today", () => navigate(2)));
        Group("Evening check", Toggle("Review open tasks at 19:00", p.Evening, v => p.Evening = v),
            Label("At 19:00 or when next available, your assistant receives open tasks and approved notes from the past week. You approve each closure.", true));
        Group("Widget", Toggle("Show the task widget", p.Widget, v => p.Widget = v),
            Label("Displays open tasks on this desktop.", true));
    }

    void Setup()
    {
        Group("Set up Notchscribe", Label("Follow the steps or jump to one section. Save when you are ready.", true),
            ButtonFor("1   Set your name and language", () => { guided = true; Select(0); }),
            ButtonFor("2   Choose a recordings folder", () => { guided = true; Select(1); }),
            ButtonFor("3   Check the assistant", () => { guided = true; Select(2); }),
            ButtonFor("4   Set up the skills", () => { guided = true; Select(3); }),
            ButtonFor("5   Choose captions and voices", () => { guided = true; Select(4); }),
            ButtonFor("6   Choose a notes destination", () => { guided = true; Select(5); }),
            ButtonFor("7   Connect your task board", () => { guided = true; Select(6); }));
    }
}
