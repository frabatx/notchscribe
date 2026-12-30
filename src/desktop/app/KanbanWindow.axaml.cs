using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using static Notchscribe.Desktop.BoardTasks;
using static Notchscribe.Desktop.BoardView;
using static Notchscribe.Desktop.TaskCards;

namespace Notchscribe.Desktop;

public partial class KanbanWindow : Window
{
    const int Batch = 24;
    readonly BoardSession session;
    readonly Lane[] lanes;
    string? project, person;
    bool saving;
    internal BoardView Editor { get; }
    internal bool Editing => Overlay.IsVisible;
    internal event Action? WidgetRequested;

    public KanbanWindow() : this(new()) { }

    internal KanbanWindow(BoardSession session)
    {
        this.session = session;
        InitializeComponent();
        Editor = new(session);
        EditorScroll.Content = Editor;
        Editor.EditorClosed += () =>
        {
            Overlay.IsVisible = false;
            Page.IsEnabled = true;
            Search.Focus();
        };
        string[] colors = ["Second", "Accent", "MutedMic", "Good"];
        lanes = Columns.Select((name, i) => new Lane(name, colors[i], this)).ToArray();
        for (int i = 0; i < lanes.Length; i++)
        {
            Grid.SetColumn(lanes[i].Root, i);
            Lanes.Children.Add(lanes[i].Root);
        }
        Project.Click += (_, _) =>
        {
            if (session.Current is not { } data) return;
            var menu = new MenuFlyout();
            Choices.Add(menu, "All projects", () => Filter(null, person));
            foreach (var tag in data.Tasks.SelectMany(t => t.Labels).Distinct().OrderBy(k => data.Projects.GetValueOrDefault(k, k)))
                Choices.Add(menu, data.Projects.GetValueOrDefault(tag, tag), () => Filter(tag, person));
            menu.ShowAt(Project);
        };
        Person.Click += (_, _) =>
        {
            if (session.Current is not { } data) return;
            var menu = new MenuFlyout();
            Choices.Add(menu, "Everyone", () => Filter(project, null));
            foreach (var name in data.Tasks.SelectMany(t => t.Assignees).Distinct()
                .OrderBy(n => n != data.Owner).ThenBy(n => n))
                Choices.Add(menu, name == data.Owner ? "You" : name, () => Filter(project, name));
            menu.ShowAt(Person);
        };
        Clear.Click += (_, _) => { Search.Text = ""; Filter(null, null); };
        Search.TextChanged += (_, _) => Filter(project, person);
        Add.Click += (_, _) => Edit(null);
        Widget.Click += (_, _) => WidgetRequested?.Invoke();
        Refresh.Click += async (_, _) => await session.Refresh();
        session.Changed += Draw;
        Closed += (_, _) => session.Changed -= Draw;
        Closing += (_, e) =>
        {
            if (e.CloseReason != WindowCloseReason.WindowClosing) return;
            if (saving || Editing) e.Cancel = true;
            if (Editing) Editor.ShowCloseHint();
        };
        KeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape)
            {
                if (drag != null) CancelDrag();
                else if (Editing) Editor.CancelEdit();
                else if (Clear.IsVisible) { Search.Text = ""; Filter(null, null); }
                else Close();
                e.Handled = true;
            }
            if (e.KeyModifiers is not (KeyModifiers.Meta or KeyModifiers.Control)) return;
            if (!Editing && e.Key == Key.F) { Search.Focus(); Search.SelectAll(); e.Handled = true; }
            if (!Editing && e.Key == Key.N) { Edit(null); e.Handled = true; }
        };
        AttachDrag();
        Draw(session.Current);
    }

    internal void Filter(string? tag, string? who)
    {
        project = tag;
        person = who;
        foreach (var lane in lanes) lane.Reset();
        Draw(session.Current);
    }

    internal void Edit(Item? task, string status = "To Do")
    {
        if (session.Current is not { Error: null } data || saving || Editing || drag != null) return;
        Page.IsEnabled = false;
        Overlay.IsVisible = true;
        EditorScroll.Offset = default;
        Editor.OpenEditor(data, task, status, project, person);
    }

    void Message(string? error)
    {
        Notice.Text = error;
        Notice.IsVisible = !string.IsNullOrEmpty(error);
    }

    void Draw(Data? snapshot)
    {
        if (drag != null) CancelDrag();
        Message(snapshot?.Error);
        Add.IsEnabled = Project.IsEnabled = Person.IsEnabled = snapshot is { Error: null };
        if (snapshot == null) { Summary.Text = "Loading tasks…"; return; }
        var query = Search.Text?.Trim() ?? "";
        ProjectName.Text = project == null ? "All projects" : snapshot.Projects.GetValueOrDefault(project, project);
        PersonName.Text = person == null ? "Everyone" : person == snapshot.Owner ? "You" : person;
        Clear.IsVisible = project != null || person != null || query != "";
        var today = DateTime.Today;
        var matches = snapshot.Tasks.Where(t => (project == null || t.Labels.Contains(project)) &&
            (person == null || t.Assignees.Contains(person)) && Matches(snapshot, t, query));
        var tasks = Ordered(matches, Day(today)).ToLookup(t => t.Status);
        int total = tasks.Sum(g => g.Count()), done = tasks["Done"].Count();
        Summary.Text = $"{total - done} open · {done} done";
        Progress.Maximum = Math.Max(1, total);
        Progress.Value = done;
        foreach (var lane in lanes)
            lane.Draw(snapshot, tasks[lane.Status].ToArray(), today);
    }

    internal async Task Move(Item task, string target)
    {
        if (saving || Editing || task.Status == target || !Columns.Contains(target)) return;
        saving = true;
        Page.IsEnabled = false;
        try
        {
            var result = await session.Move(task, target);
            if (result.Error != null) Message(result.Error);
        }
        finally { saving = false; Page.IsEnabled = true; }
    }

    sealed class Lane
    {
        readonly KanbanWindow window;
        internal readonly string Status;
        internal readonly Border Root = new() { Background = Brushes.Transparent, BorderThickness = new(0.5),
            CornerRadius = new(9), Padding = new(3) };
        readonly StackPanel cards = new() { Spacing = 8, Margin = new(0, 0, 0, 6) };
        readonly ScrollViewer scroll = new() { HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled };
        readonly TextBlock count = Text("");
        readonly Button add = new() { Content = Icon("plus", "Second") };
        int limit = Batch;

        internal Lane(string status, string color, KanbanWindow window)
        {
            Status = status;
            this.window = window;
            var dot = new Border { Width = 10, Height = 10, CornerRadius = new(5), BorderThickness = new(1.5) };
            dot.Bind(Border.BorderBrushProperty, dot.GetResourceObservable(color));
            if (status != "To Do") dot.Bind(Border.BackgroundProperty, dot.GetResourceObservable(color));
            add.Classes.Add("flat");
            AutomationProperties.SetName(add, "Add task to " + status);
            add.Click += (_, _) => window.Edit(null, status);
            var header = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7,
                Children = { dot, Text(status, 12.5, "Ink", true), count } };
            var bar = new Grid { ColumnDefinitions = new("*,Auto"), Margin = new(3, 0, 1, 8), Children = { header, add } };
            Grid.SetColumn(add, 1);
            scroll.Content = cards;
            Grid.SetRow(scroll, 1);
            Root.Child = new Grid { RowDefinitions = new("Auto,*"), Children = { bar, scroll } };
        }

        internal void Reset() { limit = Batch; scroll.Offset = default; }

        internal void Draw(Data data, Item[] tasks, DateTime today)
        {
            count.Text = tasks.Length.ToString();
            add.IsEnabled = data.Error == null;
            cards.Children.Clear();
            if (tasks.Length == 0)
            {
                var empty = Text("No tasks");
                empty.HorizontalAlignment = HorizontalAlignment.Center;
                var placeholder = new Border { Child = empty, Padding = new(0, 24), BorderThickness = new(1), CornerRadius = new(7) };
                placeholder.Bind(Border.BorderBrushProperty, placeholder.GetResourceObservable("Line"));
                cards.Children.Add(placeholder);
            }
            foreach (var task in tasks.Take(limit))
            {
                var card = Ticket(data, task, today);
                card.Click += (_, _) => window.Edit(task);
                cards.Children.Add(card);
            }
            if (tasks.Length > limit)
            {
                var more = new Button { Content = $"Show more · {tasks.Length - limit} left", HorizontalAlignment = HorizontalAlignment.Stretch };
                more.Classes.Add("flat");
                more.Click += (_, _) => { limit += Batch; Draw(data, tasks, today); };
                cards.Children.Add(more);
            }
        }
    }
}
