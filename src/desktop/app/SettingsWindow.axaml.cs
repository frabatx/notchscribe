using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;

namespace Notchscribe.Desktop;

public partial class SettingsWindow : Window
{
    internal static readonly string[] Pages = ["General", "Recording", "Providers", "Skills", "Voices", "Notes", "Board"];
    readonly List<StackPanel> pages = [];
    readonly Preferences p;
    readonly Action<Preferences> apply;
    readonly Action<int> navigate;
    readonly Func<bool> busy;
    internal Preferences Draft => p;
    internal bool Working => working;
    bool working;
    internal int Index => Navigation.SelectedIndex;

    public SettingsWindow() : this(new(), _ => { }, _ => { }, () => true) { }

    internal SettingsWindow(Preferences settings, Action<Preferences> save, Action<int> open, Func<bool> blocked)
    {
        p = settings; apply = save; navigate = open; busy = blocked;
        InitializeComponent();
        if (p.Glass)
        {
            TransparencyLevelHint = OperatingSystem.IsMacOS() ? [WindowTransparencyLevel.Transparent]
                : [WindowTransparencyLevel.AcrylicBlur, WindowTransparencyLevel.Blur, WindowTransparencyLevel.None];
            Opened += (_, _) =>
            {
                if (OperatingSystem.IsMacOS() && TryGetPlatformHandle() is { Handle: not 0 } handle)
                {
                    bool dark = ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark;
                    if (File.Exists(Path.Combine(AppContext.BaseDirectory, "libStudioMenu.dylib")) &&
                        Mac.studio_sidebar(handle.Handle, dark ? 1 : 0) != 0)
                    {
                        SetGlass(true);
                        ActualThemeVariantChanged += (_, _) => Mac.studio_sidebar(handle.Handle,
                            ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark ? 1 : 0);
                    }
                }
                else if (OperatingSystem.IsWindows()) SetWindowsGlass();
            };
            PropertyChanged += (_, e) =>
            {
                if (OperatingSystem.IsWindows() && e.Property == ActualTransparencyLevelProperty) SetWindowsGlass();
            };
        }
        void AddPage(string title, string icon, Action build, Dock dock = Dock.Top)
        {
            var row = new ListBoxItem { Content = Line(new Glyph { Kind = icon }, Label(title)) };
            AutomationProperties.SetName(row, title);
            DockPanel.SetDock(row, dock);
            Navigation.Items.Add(row);
            var page = new StackPanel { Spacing = 20, IsVisible = false };
            pages.Add(page);
            Sections.Children.Add(page);
            build();
        }
        AddPage(Pages[0], "sun", General);
        AddPage(Pages[1], "monitor", Recording);
        AddPage(Pages[2], "layers", Assistant);
        AddPage(Pages[3], "mark", Skills);
        AddPage(Pages[4], "wave", Voices);
        AddPage(Pages[5], "note", Notes);
        AddPage(Pages[6], "today", Board);
        AddPage("Setup guide", "book", Setup, Dock.Bottom);
        Navigation.SelectionChanged += (_, _) =>
        {
            if (Index >= 0) ShowPage(Index);
        };
        Cancel.Click += (_, _) => Close();
        Save.Click += (_, _) => Commit();
        Next.Click += (_, _) => Advance();
        Previous.Click += (_, _) => GoToStep(step - 1);
        KeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape && !working) Close();
            if (e.Key == Key.S && e.KeyModifiers is KeyModifiers.Meta or KeyModifiers.Control && !working) Commit();
        };
        Closing += (_, e) => { if (working) e.Cancel = true; };
        if (Index < 0) Select(0);
        else ShowPage(Index);
    }

    void SetWindowsGlass() => SetGlass(ActualTransparencyLevel == WindowTransparencyLevel.AcrylicBlur ||
        ActualTransparencyLevel == WindowTransparencyLevel.Blur);

    void SetGlass(bool active)
    {
        Backdrop.Classes.Set("glass", active);
        Sidebar.Classes.Set("glass", active);
    }

    bool Guided => Index == Pages.Length;
    internal void Select(int index)
    {
        if (!working) Navigation.SelectedIndex = index;
    }

    void ShowPage(int index)
    {
        if (Guided) step = 0;
        Scroll.Offset = default;
        Message.Text = "";
        Display(index);
    }

    void Commit()
    {
        if (working || (Guided && step != Guide.Length - 1)) return;
        try
        {
            if (busy()) throw new InvalidOperationException("Finish recording or processing before saving.");
            ValidateArchive();
            p.PrepareProviders();
            p.Validate();
            apply(p);
            Close();
        }
        catch (Exception ex) { Error(ex); }
    }

    void Error(Exception ex)
    {
        Message.Text = ex is InvalidDataException or InvalidOperationException && !string.IsNullOrEmpty(ex.Message)
            ? ex.Message : "Could not complete the operation. Check access and try again.";
        Preferences.Log("Settings operation failed · " + ex.GetType().Name);
    }

    async Task Run(Func<Task> action)
    {
        if (working) return;
        if (busy()) { Message.Text = "Finish recording or processing first."; return; }
        working = true;
        Next.IsEnabled = Previous.IsEnabled = Sections.IsEnabled = Save.IsEnabled = Navigation.IsEnabled = Cancel.IsEnabled = false;
        Message.Text = "Working…";
        try { await action(); if (Message.Text == "Working…") Message.Text = ""; }
        catch (Exception ex) { Error(ex); }
        finally
        {
            working = false;
            Next.IsEnabled = Previous.IsEnabled = Sections.IsEnabled = Save.IsEnabled = Navigation.IsEnabled = Cancel.IsEnabled = true;
        }
    }

    static TextBlock Label(string text, bool small = false)
    {
        var label = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
        if (small) label.Classes.Add("caption");
        return label;
    }
    static StackPanel Line(params Control[] controls)
    {
        var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7 };
        foreach (var c in controls) line.Children.Add(c);
        return line;
    }
    static Grid Row(string text, Control field)
    {
        var row = new Grid { ColumnDefinitions = new("128,*"), ColumnSpacing = 10 };
        var label = Label(text);
        row.Children.Add(label);
        AutomationProperties.SetName(field, text);
        Grid.SetColumn(field, 1);
        row.Children.Add(field);
        return row;
    }
    static Grid Fill(Control field, Control action)
    {
        var row = new Grid { ColumnDefinitions = new("*,Auto"), ColumnSpacing = 7 };
        row.Children.Add(field); Grid.SetColumn(action, 1); row.Children.Add(action);
        return row;
    }
    StackPanel Group(string title, params Control[] children)
    {
        var header = Label(title);
        header.Classes.Add("subheading");
        var group = new StackPanel { Spacing = 8, Children = { header } };
        foreach (var child in children) group.Children.Add(child);
        pages[^1].Children.Add(group);
        return group;
    }
    static Button ButtonFor(string title, Action run)
    {
        var b = new Button { Content = title, VerticalAlignment = VerticalAlignment.Center };
        b.Click += (_, _) => run();
        return b;
    }
    Button ActionButton(string title, Func<Task> run)
    {
        var b = new Button { Content = title };
        b.Click += async (_, _) => await Run(run);
        return b;
    }
    Button Confirm(string title, Func<Task> execute)
    {
        var button = new Button { Content = title };
        bool armed = false;
        button.Click += async (_, _) =>
        {
            if (!armed) { armed = true; button.Content = "Confirm"; return; }
            button.Content = title; armed = false;
            await Run(execute);
        };
        button.LostFocus += (_, _) => { armed = false; button.Content = title; };
        return button;
    }
    static CheckBox Toggle(string title, bool value, Action<bool> set)
    {
        var box = new CheckBox { Content = Label(title), IsChecked = value };
        box.Classes.Add("box");
        box.IsCheckedChanged += (_, _) => set(box.IsChecked == true);
        return box;
    }
    static TextBox Input(string value, Action<string> set, string hint = "")
    {
        var input = new TextBox { Text = value, PlaceholderText = hint, MaxLength = 1000 };
        input.TextChanging += (_, _) => set(input.Text?.Trim() ?? "");
        return input;
    }
    static Button ChoiceButton(TextBlock label)
    {
        label.TextTrimming = TextTrimming.CharacterEllipsis;
        var button = new Button { Content = Fill(label, new Glyph { Kind = "choice", Width = 13, Height = 13 }) };
        button.Classes.Add("pick");
        return button;
    }
    static Button Pick(string selected, string[] choices, Action<string> change)
    {
        var label = new TextBlock { Text = selected };
        var button = ChoiceButton(label);
        button.Click += (_, _) => Choices.Show(button, choices.Select(name =>
            (name, (Action)(() => { label.Text = name; change(name); }))));
        return button;
    }
    Control Folder(string name, string path, Action<string> assign, Func<Task>? chosen = null)
    {
        var input = Input(path, assign);
        ToolTip.SetTip(input, path);
        var choose = ActionButton("Choose…", async () =>
        {
            var result = await StorageProvider.OpenFolderPickerAsync(new() { Title = name, AllowMultiple = false });
            if (result.FirstOrDefault()?.TryGetLocalPath() is { } folder)
            {
                assign(folder); input.Text = folder; ToolTip.SetTip(input, folder);
                if (chosen != null) await chosen();
            }
        });
        return Row(name, Fill(input, choose));
    }
}
