using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;

namespace Notchscribe.Desktop;

public partial class LibraryView : UserControl
{
    internal record Person(string Name, int Calls, double Minutes, string[] Aliases);
    internal record Group(string Id, string Label, string Sample, string? Resembles, int Calls, double Minutes,
        bool Here, bool CanPlay, bool Learns);
    internal record Snapshot(Person[] People, Group[] Groups, string Message);
    IReviewService? service;
    Snapshot data = new([], [], "");
    string current = "", action = "", id = "", playing = "", filter = "All";
    int limit = 20;
    internal bool Busy { get; private set; }
    internal event Action? Idle;
    internal event Action? Editing;

    public LibraryView()
    {
        InitializeComponent();
        Refresh.Click += (_, _) => Reload(current);
        Search.TextChanged += (_, _) => { limit = 20; Draw(); };
        More.Click += (_, _) => { limit += 20; Draw(); };
        Filter.Click += (_, _) => Choices.Show(Filter, new[] { "All", "This call", "Unnamed", "Known" }.Select(value =>
            (value, (Action)(() => { filter = value; Filter.Content = value + " ▾"; limit = 20; Draw(); }))));
        Known.Click += (_, _) => Choices.Show(Known, data.People.Select(p =>
            (p.Name, (Action)(() => PersonName.Text = p.Name))));
        Play.Click += (_, _) => Listen(id);
        Cancel.Click += (_, _) => CancelEdit();
        Confirm.Click += (_, _) => Send(action, id);
        PersonName.TextChanged += (_, _) => Validate();
    }

    internal void Attach(IReviewService device)
    {
        service = device;
        service.Changed += (_, state, text) =>
        {
            if (state == "clipEnded" || state == "clipPlaying")
            {
                playing = state == "clipPlaying" ? text : "";
                Play.Content = playing == "" ? "Play clip" : "Stop";
                if (Browser.IsVisible) Draw();
                return;
            }
            if (state is not ("people" or "peopleFailed")) return;
            Busy = false;
            IsEnabled = true;
            playing = "";
            if (state == "people")
            {
                data = JsonSerializer.Deserialize<Snapshot>(text, JsonSerializerOptions.Web)!;
                Browser.IsVisible = Refresh.IsVisible = true;
                Editor.IsVisible = false;
                Draw();
                Show(data.Message);
            }
            else
            {
                Play.Content = "Play clip";
                if (Browser.IsVisible) Draw();
                Show(text);
            }
            Idle?.Invoke();
        };
    }

    void Show(string message)
    {
        Message.Text = message;
        Message.IsVisible = message != "";
    }

    internal void Reload(string folder)
    {
        if (service == null || Busy || (Editor.IsVisible && folder == current)) return;
        current = folder;
        Send("peopleList", "");
    }

    void Send(string request, string key)
    {
        if (Busy || service == null) return;
        Stop();
        Busy = true;
        IsEnabled = false;
        Show(request == "peopleList" ? "Reading voices…" : "Updating voices…");
        service.Send(request, current, JsonSerializer.Serialize(new
        {
            id = key, name = PersonName.Text?.Trim() ?? "", all = AllCalls.IsChecked == true
        }));
    }

    internal void Stop()
    {
        if (playing == "") return;
        playing = "";
        service?.Send("peopleStop", current);
    }

    void Listen(string key)
    {
        if (playing != "") { Stop(); return; }
        playing = key;
        service?.Send("peoplePlay", current, JsonSerializer.Serialize(new { id = key, name = "", all = false }));
    }

    void Validate()
    {
        if (!Editor.IsVisible) return;
        var name = PersonName.Text?.Trim() ?? "";
        Confirm.IsEnabled = !NameRow.IsVisible || name != "" && name != id;
        if (action == "peopleRename")
            Confirm.Content = data.People.Any(p => p.Name == name && name != id) ? "Merge" : "Rename";
    }

    internal bool CancelEdit()
    {
        if (Busy || !Editor.IsVisible) return false;
        Stop();
        Show("");
        Editor.IsVisible = false;
        Browser.IsVisible = Refresh.IsVisible = true;
        Draw();
        return true;
    }

    void Edit(string command, string key, Group? group = null)
    {
        Stop();
        Show("");
        id = key;
        action = command;
        Browser.IsVisible = Refresh.IsVisible = false;
        Editor.IsVisible = true;
        Heading.Text = group?.Label ?? key;
        NameRow.IsVisible = command is "peopleName" or "peopleRename";
        PersonName.Text = command == "peopleRename" ? key : "";
        Known.IsVisible = data.People.Length > 0;
        AllCalls.IsVisible = command == "peopleName" && group is { Calls: > 1, Here: true };
        AllCalls.IsChecked = !AllCalls.IsVisible;
        Play.IsVisible = group?.CanPlay == true;
        Play.Content = "Play clip";
        var (label, hint) = command switch
        {
            "peopleForget" => ("Forget", "Delete this person’s voiceprints from the local library? Existing transcripts stay unchanged."),
            "peopleRename" => ("Rename", "Future transcripts use this name. Choosing an existing name merges the two voices."),
            "peopleIgnore" => ("Ignore", $"Delete the unnamed voiceprints for this group in {Calls(group!.Calls)} and stop suggesting them?"),
            _ => ("Name voice", (group!.Here ? "Update this transcript and any pending draft." :
                $"Update transcripts and pending drafts in {Calls(group.Calls)}.") +
                (group.Learns ? " This device can learn from calls with recognition enabled." : " No voiceprint will be saved."))
        };
        Confirm.Content = label;
        Hint.Text = hint;
        Validate();
        Editing?.Invoke();
        if (NameRow.IsVisible) { PersonName.Focus(); PersonName.SelectAll(); }
    }

    static Button ActionButton(string text, Action run)
    {
        var button = new Button { Content = text, VerticalAlignment = VerticalAlignment.Center };
        button.Classes.Add("mini");
        button.Click += (_, _) => run();
        return button;
    }

    static Border Row(string title, string detail, params Button[] buttons)
    {
        var grid = new Grid { ColumnDefinitions = new("*,Auto"), ColumnSpacing = 6 };
        var body = new StackPanel { Spacing = 2 };
        body.Children.Add(new TextBlock { Text = title, TextWrapping = TextWrapping.Wrap, FontWeight = FontWeight.Medium });
        var caption = new TextBlock { Text = detail, TextWrapping = TextWrapping.Wrap, MaxLines = 3,
            TextTrimming = TextTrimming.CharacterEllipsis };
        caption.Classes.Add("small");
        body.Children.Add(caption);
        grid.Children.Add(body);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        foreach (var button in buttons) actions.Children.Add(button);
        Grid.SetColumn(actions, 1);
        grid.Children.Add(actions);
        var border = new Border { Child = grid };
        border.Classes.Add("card");
        return border;
    }

    static string Calls(int count) => count == 1 ? "1 call" : $"{count} calls";

    void Draw()
    {
        Rows.Children.Clear();
        Count.Text = $"{data.People.Length} known · {data.Groups.Length} unnamed · On this device";
        int n = 0;
        bool Match(string value) => value.Contains(Search.Text?.Trim() ?? "", StringComparison.OrdinalIgnoreCase);
        foreach (var group in data.Groups)
        {
            if (filter == "Known" || filter == "This call" && !group.Here ||
                !Match(group.Label + " " + group.Sample + " " + group.Resembles) || ++n > limit) continue;
            var listen = ActionButton(playing == group.Id ? "Stop" : "Play", () => Listen(group.Id));
            listen.IsEnabled = group.CanPlay;
            var hint = string.IsNullOrEmpty(group.Resembles) ? "" : $"Possibly {group.Resembles} · ";
            Rows.Children.Add(Row((group.Here ? "This call · " : "") + group.Label,
                $"{hint}{Calls(group.Calls)} · {group.Minutes:0.#} min\n{group.Sample}", listen,
                ActionButton("Name", () => Edit("peopleName", group.Id, group)),
                ActionButton("Ignore", () => Edit("peopleIgnore", group.Id, group))));
        }
        foreach (var person in data.People)
        {
            var aliases = string.Join(", ", person.Aliases);
            if (filter is "Unnamed" or "This call" || !Match(person.Name + " " + aliases) || ++n > limit) continue;
            Rows.Children.Add(Row(person.Name, $"{Calls(person.Calls)} · {person.Minutes:0.#} min" +
                (aliases == "" ? "" : " · Also " + aliases),
                ActionButton("Rename", () => Edit("peopleRename", person.Name)),
                ActionButton("Forget", () => Edit("peopleForget", person.Name))));
        }
        if (n == 0) Rows.Children.Add(new TextBlock { Text = "No matching voices." });
        More.IsVisible = n > limit;
    }
}
