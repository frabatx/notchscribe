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
    internal static readonly string[] Pages = ["General", "Recording", "Assistant", "Skills", "Voices", "Notes", "Board"];
    static readonly string[] Icons = ["sun", "monitor", "layers", "mark", "wave", "note", "today"];
    readonly List<Button> entries = [];
    readonly List<StackPanel> pages = [];
    readonly Preferences p;
    readonly Action<Preferences> apply;
    readonly Action<int> navigate;
    readonly Func<bool> busy;
    internal Preferences Draft => p;
    internal bool Working => working;
    bool working;
    internal int Index { get; private set; }

    public SettingsWindow() : this(new(), _ => { }, _ => { }, () => true) { }

    internal SettingsWindow(Preferences settings, Action<Preferences> save, Action<int> open, Func<bool> blocked)
    {
        p = settings; apply = save; navigate = open; busy = blocked;
        InitializeComponent();
        for (int i = 0; i < Pages.Length; i++)
        {
            int index = i;
            var button = ButtonFor(Pages[i], () => Select(index));
            button.Classes.Add("side");
            button.Content = Line(new Glyph { Kind = Icons[i], Width = 16, Height = 16 }, Label(Pages[i]));
            Navigation.Children.Add(button);
            entries.Add(button);
        }
        foreach (Action build in new Action[] { General, Recording, Assistant, Skills, Voices, Notes, Board, Setup })
        {
            var page = new StackPanel { Spacing = 13, IsVisible = false };
            pages.Add(page); Sections.Children.Add(page);
            build();
        }
        Guide.Click += (_, _) => Select(Pages.Length);
        Cancel.Click += (_, _) => Close();
        Save.Click += (_, _) => Commit();
        Next.Click += (_, _) => Select(Index + 1);
        Previous.Click += (_, _) => Select(Index - 1);
        KeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape && !working) Close();
            if (e.Key == Key.S && e.KeyModifiers is KeyModifiers.Meta or KeyModifiers.Control && !working) Commit();
        };
        Closing += (_, e) => { if (working) e.Cancel = true; };
        Select(0);
    }

    bool guided;
    internal void Select(int index)
    {
        if (working) return;
        if (index == Pages.Length) guided = false;
        Next.IsVisible = guided && index < Pages.Length - 1;
        Previous.IsVisible = guided && index > 0;
        Save.Content = guided && index == Pages.Length - 1 ? "Finish" : "Save";
        Index = index;
        Heading.Text = index == Pages.Length ? "Setup guide" : Pages[index];
        for (int i = 0; i < pages.Count; i++)
        {
            pages[i].IsVisible = index == i;
            (i < entries.Count ? entries[i] : Guide).Classes.Set("selected", index == i);
        }
        Scroll.Offset = default;
        Message.Text = "";
    }

    void Commit()
    {
        if (working) return;
        try
        {
            if (busy()) throw new InvalidOperationException("Finish recording or processing before saving.");
            if (p.Destination == "notion" && (p.NotionDisconnected || p.Database.Length == 0))
                throw new InvalidDataException("Connect Notion and choose a database first.");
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
        Next.IsEnabled = Previous.IsEnabled = Sections.IsEnabled = Save.IsEnabled = Navigation.IsEnabled = Guide.IsEnabled = Cancel.IsEnabled = false;
        Message.Text = "Working…";
        try { await action(); if (Message.Text == "Working…") Message.Text = ""; }
        catch (Exception ex) { Error(ex); }
        finally
        {
            working = false;
            Next.IsEnabled = Previous.IsEnabled = Sections.IsEnabled = Save.IsEnabled = Navigation.IsEnabled = Guide.IsEnabled = Cancel.IsEnabled = true;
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
    void Group(string title, params Control[] children)
    {
        var header = Label(title); header.FontSize = 12; header.FontWeight = FontWeight.SemiBold;
        var stack = new StackPanel { Spacing = 9 };
        foreach (var child in children) stack.Children.Add(child);
        var card = new Border { Child = stack, Padding = new Thickness(14, 10) };
        card.Classes.Add("card");
        pages[^1].Children.Add(new StackPanel { Spacing = 6, Children = { header, card } });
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
    static Button Pick(string selected, string[] choices, Action<string> change)
    {
        var label = new TextBlock { Text = selected, TextTrimming = TextTrimming.CharacterEllipsis };
        var button = new Button { Content = Fill(label, new Glyph { Kind = "choice", Width = 13, Height = 13 }) };
        button.Classes.Add("pick");
        button.Click += (_, _) => Choices.Show(button, choices.Select(name =>
            (name, (Action)(() => { label.Text = name; change(name); }))));
        return button;
    }
    Control Folder(string name, string path, Action<string> assign)
    {
        var input = Input(path, assign);
        ToolTip.SetTip(input, path);
        var choose = ActionButton("Choose…", async () =>
        {
            var result = await StorageProvider.OpenFolderPickerAsync(new() { Title = name, AllowMultiple = false });
            if (result.FirstOrDefault()?.TryGetLocalPath() is { } folder)
            { assign(folder); input.Text = folder; ToolTip.SetTip(input, folder); }
        });
        return Row(name, Fill(input, choose));
    }
}
