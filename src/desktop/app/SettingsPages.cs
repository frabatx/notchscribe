using Avalonia;
using Avalonia.Controls;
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
        panelOptions = Group("Panel", Row("Appearance", appearance),
            Row("Text size", TextSize(p.PanelTextSize, 14, value => p.PanelTextSize = value)),
            Glass, AtBottom);
        updateOptions = Group("Updates", Toggle("Check for desktop releases daily", p.CheckUpdates, value => p.CheckUpdates = value),
            Line(ActionButton("Check now", async () => Message.Text = await DesktopUpdates.Check()),
                ActionButton("Download verified update", async () => Message.Text = await DesktopUpdates.Download())));
        advanced = Group("Advanced", Line(ButtonFor("Settings folder", () => OpenPath(Preferences.Root)),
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
        customPresets = Group("Custom presets", Label("Choose a saved preset in Record → Share. Notes always need approval.", true), list,
            ButtonFor("+ New preset", () =>
            {
                int n = 1;
                while (p.Presets.Any(item => item.Name == $"Preset {n}")) n++;
                p.Presets.Add(new($"Preset {n}", "Audio only", true, false, false)); Show();
                Avalonia.Threading.Dispatcher.UIThread.Post(Scroll.ScrollToEnd);
            }));
    }

    void Voices()
    {
        Group("Live captions", Row("Language", Pick(p.Captions, ["Italian", "English", "Off"], v => p.Captions = v)),
            Row("Text size", TextSize(p.Size, 16, value => p.Size = value)),
            Toggle("Show timestamps", p.Times, v => p.Times = v));
        voiceLibrary = Group("Voice library", Toggle("Ask to recognize voices for new calls", p.Voices, v => p.Voices = v),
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
        ArchiveFields();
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
        notionGroup = Group("Notion", Credential("notion"), Row("Database", database),
            Line(ActionButton("Check properties", () => Schema("schema")), Confirm("Add missing properties", () => Schema("prepare"))),
            Confirm("Create call views", () => Schema("callViews")));
        UpdateArchive();
        var origin = Folder("Source folder", "", v => sourceFolder = v);
        transferGroup = Group("Bring in calls", Label("Copy into the saved destination. Save any destination changes first. Originals stay in place.", true),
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
            Label("Open the widget when Notchscribe starts.", true));
    }

}
