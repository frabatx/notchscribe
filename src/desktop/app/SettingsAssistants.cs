using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;

namespace Notchscribe.Desktop;

public partial class SettingsWindow
{
    readonly StackPanel providerRows = new() { Spacing = 2, Margin = new(6) };
    readonly StackPanel details = new() { Spacing = 12, Margin = new(16, 13) };
    readonly Dictionary<string, string> signIns = [];
    string AssistantName => p.Active?.Name ?? (p.Assistant switch
    {
        "automatic" => "Automatic", "claude" => "Claude Code", "codex" => "Codex", "api" => "Claude API", _ => "Off"
    });

    static Glyph Symbol(string name, double size = 15) => new() { Kind = name, Width = size, Height = size };

    static Button IconButton(Button button, string kind)
    {
        string title = button.Content?.ToString() ?? "";
        AutomationProperties.SetName(button, title);
        ToolTip.SetTip(button, title);
        button.Content = Symbol(kind);
        button.Width = 30;
        button.Padding = new Thickness(3);
        return button;
    }

    static TextBlock Single(string value, bool caption = false)
    {
        var label = Label(value, caption);
        label.TextWrapping = TextWrapping.NoWrap;
        label.TextTrimming = TextTrimming.CharacterEllipsis;
        ToolTip.SetTip(label, value);
        return label;
    }

    void Assistant()
    {
        var add = new Button { Content = Line(Symbol("plus", 13), Label("Add provider")) };
        AutomationProperties.SetName(add, "Add provider");
        add.Click += (_, _) => Choices.Show(add, new[] { ("Claude Code", "claude"), ("Codex", "codex"), ("Claude API", "api") }
            .Select(type => (type.Item1, (Action)(() => AddProvider(type.Item2)))));
        var refresh = IconButton(ButtonFor("Find installed providers", () =>
        {
            var before = p.Providers.Count;
            AssistantDiscovery.Discover(p, false);
            EditProvider(p.Active ?? p.Providers.FirstOrDefault());
            Message.Text = p.Providers.Count == before ? "No new providers found." : "Added installed providers.";
        }), "refresh");
        var header = Label("Accounts");
        header.Classes.Add("subheading");
        var pane = new Grid { Classes = { "providerPane" }, ColumnDefinitions = new("0.41*,*"), MinHeight = 318 };
        var right = new Border { Child = details, BorderThickness = new Thickness(1,0,0,0) };
        right.Bind(Border.BorderBrushProperty, right.GetResourceObservable("Line"));
        Grid.SetColumn(right, 1);
        pane.Children.Add(providerRows);
        pane.Children.Add(right);
        var border = new Border { Child = pane, CornerRadius = new(8), BorderThickness = new(1) };
        border.Bind(Border.BorderBrushProperty, border.GetResourceObservable("Line"));
        pages[^1].Children.Add(new StackPanel { Spacing = 10, Children =
        {
            Fill(header, Line(refresh, add)), border
        }});
        EditProvider(p.Active ?? p.Providers.FirstOrDefault());
    }

    internal void AddProvider(string kind)
    {
        var profile = new ProviderProfile { Kind = kind };
        profile.Name = AssistantDiscovery.Unique(p, profile.Title);
        profile.Command = AssistantDiscovery.ResolveName(profile.Family);
        p.Providers.Add(profile);
        EditProvider(profile);
    }

    internal void EditProvider(ProviderProfile? selected)
    {
        Message.Text = "";
        details.Children.Clear();
        DrawProviders(selected);
        if (selected == null)
        {
            details.Children.Add(Label("Add a provider or look for an installed command."));
            return;
        }
        var item = selected;
        bool active = item == p.Active;
        var title = Single(item.Title);
        title.Classes.Add("profileTitle");
        var status = Label("", true);
        var choose = ActionButton("Use for drafts", () =>
        {
            p.ChooseProvider(item);
            EditProvider(item);
            return Task.CompletedTask;
        });
        choose.Classes.Add("mini");
        var badge = Label("In use", true);
        badge.Classes.Add("good");
        var inUse = Line(Symbol("check", 13), badge);
        if (active && (OperatingSystem.IsWindows() || p.Profile.Length == 0))
        {
            var mode = OperatingSystem.IsWindows() ? "" : "automatic";
            var reset = ButtonFor(mode == "" ? "Turn off" : "Automatic", () =>
            {
                p.DefaultMode(mode);
                EditProvider(item);
            });
            reset.Classes.Add("mini");
            inUse.Children.Add(reset);
        }
        details.Children.Add(Fill(title, active ? inUse : choose));

        void Changed()
        {
            status.Text = signIns.GetValueOrDefault(item.Key, "");
            status.Classes.Set("good", status.Text.StartsWith("Signed in"));
            DrawProviders(item);
        }

        static StackPanel Field(string title, Control field)
        {
            var label = Label(title);
            label.Classes.Add("field");
            AutomationProperties.SetName(field, title);
            return new StackPanel { Spacing = 4, Children = { label, field } };
        }
        var name = Input(item.Name, text => { item.Name = text; Changed(); });
        name.MaxLength = 42;
        details.Children.Add(Field("Display name", name));

        var folder = Input(item.ConfigFolder, text => { item.ConfigFolder = text; Changed(); });
        void FolderHint()
        {
            var own = item.LauncherFolder();
            folder.PlaceholderText = own != "" ? own : "Launcher default";
            ToolTip.SetTip(folder, own != "" ? "This command sets " + own + "." : "Sets " + item.Variable + " for this profile.");
        }
        FolderHint();
        var command = Input(item.Command, text => { item.Command = text; FolderHint(); Changed(); }, "Command or full path");
        var browse = IconButton(ActionButton("Choose executable", async () =>
        {
            var files = await StorageProvider.OpenFilePickerAsync(new() { Title = "Choose a trusted executable", AllowMultiple = false });
            if (files.FirstOrDefault()?.TryGetLocalPath() is not { } path) return;
            if (!ProviderProfile.Runnable(path)) throw new InvalidDataException("Choose a local executable.");
            command.Text = path;
        }), "folder");
        details.Children.Add(Field("Command", Fill(command, browse)));

        var pick = IconButton(ActionButton("Choose config folder", async () =>
        {
            var dirs = await StorageProvider.OpenFolderPickerAsync(new() { Title = "Config folder", AllowMultiple = false });
            if (dirs.FirstOrDefault()?.TryGetLocalPath() is { } path) folder.Text = path;
        }), "folder");
        details.Children.Add(Field("Config folder", Fill(folder, pick)));
        if (item.Kind == "api") details.Children.Add(Credential("api"));
        else
        {
            var check = ActionButton("Check sign-in", async () =>
            {
                status.Text = "Checking…";
                status.Classes.Remove("good");
                signIns.Remove(item.Key);
                try { signIns[item.Key] = await AssistantTools.Status(item); }
                catch { status.Text = "Check failed"; throw; }
                Changed();
            });
            details.Children.Add(Fill(status, check));
        }
        var remove = Confirm("Remove", () =>
        {
            p.Providers.Remove(item);
            EditProvider(p.Active ?? p.Providers.FirstOrDefault());
            return Task.CompletedTask;
        });
        remove.Classes.Add("mini");
        remove.IsVisible = !active;
        ToolTip.SetTip(remove, "Forget this profile in Notchscribe. Keeps the command and config folder.");
        if (item.Kind != "codex")
        {
            var models = Pick(p.Model == "opus" ? "Opus" : "Sonnet", ["Sonnet", "Opus"], v => p.Model = v.ToLowerInvariant());
            details.Children.Add(Fill(Fill(Label("Claude model"), models), remove));
        }
        else if (!active) details.Children.Add(remove);
        Changed();
    }

    void DrawProviders(ProviderProfile? editing)
    {
        providerRows.Children.Clear();
        foreach (var item in p.Providers)
        {
            var icon = Symbol(item.Family == "claude" ? "rays" : "terminal", 16);
            icon.Foreground = item.Family == "claude" ? SolidColorBrush.Parse("#D08762") : SolidColorBrush.Parse("#649B9C");
            var name = Single(item.Name);
            name.Classes.Add("field");
            var secondary = item.ConfigFolder.Length > 0 ? item.ConfigFolder : Path.GetFileName(item.Command);
            var detail = Single(item == p.Active ? "Notes & tasks" : secondary, true);
            detail.Classes.Set("good", item == p.Active);
            var pair = new StackPanel { Children = { name, detail } };
            var grid = new Grid { ColumnDefinitions = new("Auto,*"), ColumnSpacing = 8 };
            Grid.SetColumn(pair, 1);
            grid.Children.Add(icon);
            grid.Children.Add(pair);
            var button = ButtonFor(item.Name, () => EditProvider(item));
            button.Content = grid;
            button.Classes.Add("provider");
            button.Classes.Set("chosen", editing == item);
            AutomationProperties.SetName(button, item.Name);
            ToolTip.SetTip(button, item.Command);
            providerRows.Children.Add(button);
        }
    }
}
