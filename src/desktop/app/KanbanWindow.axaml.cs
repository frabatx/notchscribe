using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using static Notchscribe.Desktop.BoardTasks;
using static Notchscribe.Desktop.BoardView;

namespace Notchscribe.Desktop;

public partial class KanbanWindow : Window
{
    const int Batch = 24;
    readonly BoardSession session;
    readonly KanbanOrder order;
    readonly Lane[] lanes;
    string? project, person;
    bool saving;
    internal BoardView Editor { get; }
    internal bool Editing => Overlay.IsVisible;
    internal bool Moving => drag != null || saving;
    internal event Action? WidgetRequested;

    public KanbanWindow() : this(new()) { }

    internal KanbanWindow(BoardSession session, KanbanOrder? order = null)
    {
        this.session = session;
        this.order = order ?? new();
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
        if (saving) return;
        if (drag != null) CancelDrag();
        Message(snapshot?.Error);
        Add.IsEnabled = Project.IsEnabled = Person.IsEnabled = snapshot is { Error: null };
        if (snapshot == null) { Summary.Text = "Loading tasks…"; return; }
        var query = Search.Text?.Trim() ?? "";
        ProjectName.Text = project == null ? "All projects" : snapshot.Projects.GetValueOrDefault(project, project);
        PersonName.Text = person == null ? "Everyone" : person == snapshot.Owner ? "You" : person;
        Clear.IsVisible = project != null || person != null || query != "";
        var today = DateTime.Today;
        var tasks = Ordered(snapshot.Tasks, Day(today)).ToLookup(t => t.Status);
        int total = 0, done = 0;
        foreach (var lane in lanes)
        {
            var visible = order.Apply(lane.Status, tasks[lane.Status]).Where(t =>
                (project == null || t.Labels.Contains(project)) && (person == null || t.Assignees.Contains(person))
                && Matches(snapshot, t, query)).ToArray();
            total += visible.Length;
            if (lane.Status == "Done") done = visible.Length;
            lane.Draw(snapshot, visible, today);
        }
        Summary.Text = $"{total - done} open · {done} done";
        Progress.Maximum = Math.Max(1, total);
        Progress.Value = done;
    }

    internal async Task Move(Item task, string target, int? slot = null)
    {
        if (saving || Editing || !Columns.Contains(target) || session.Current is not { } current) return;
        var lane = lanes.Single(l => l.Status == target);
        bool same = task.Status == target;
        bool unchanged = same && (slot == null || slot == lane.IndexOf(task));
        if (unchanged && lifted == null) return;
        var (before, after) = lane.Neighbors(task, slot);
        saving = true;
        Page.IsHitTestVisible = false;
        string? error = null;
        try
        {
            var landing = Settle(lane);
            var result = same ? current : await session.Move(task, target);
            await landing;
            error = result.Error;
            if (error == null && !unchanged && slot is int position)
            {
                lane.Include(position);
                if (!order.Place(result, target, task.Id, before, after))
                    error = "Card order will reset when you reopen the board.";
            }
        }
        finally
        {
            saving = false;
            Page.IsHitTestVisible = true;
            Draw(session.Current);
            if (error != null) Message(error);
        }
    }
}
