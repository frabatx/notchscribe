using Avalonia;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using Avalonia.VisualTree;
using static Notchscribe.Desktop.BoardTasks;
using static Notchscribe.Desktop.BoardView;

namespace Notchscribe.Desktop;

internal static class KanbanTests
{
    [System.Runtime.InteropServices.DllImport("StudioMenu")]
    static extern void studio_test_drag(nint handle, double x, double y, double endX, double endY);

    static void Click(Button b) => b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));

    internal static async Task Run(PanelHost host, string path, Action<bool, string> check)
    {
        var board = host.Panel.Board;
        var slowRead = new TaskCompletionSource<Data>();
        var requests = new List<string>();
        var session = new BoardSession();
        session.Send = request =>
        {
            requests.Add(request.Action);
            return request.Action == "list" ? slowRead.Task : Task.FromResult(new Data([], "Host", [], [], null));
        };
        var first = session.Refresh();
        var second = session.Run(new("add"));
        check(session.Busy && requests.SequenceEqual(["list"]), "edits wait for pending desktop reads");
        slowRead.SetResult(new([], "", [], [], null));
        await Task.WhenAll(first, second);
        check(!session.Busy && session.Current?.Owner == "Host" && requests.SequenceEqual(["list", "add"]),
            "the most recent write wins");
        session.ForgetFolder();
        check(session.Current == null, "switching folders forgets the old snapshot");
        var today = DateTime.Today;
        var notes = new[] { Path.Combine(Path.GetTempPath(), "Weekly sync.md") };
        Item Sample(int number, string title, string status, string person, string label, int? due = null) =>
            new($"TASK-{number}", title, status, [person], [label], "2026-01-03", null,
                due == null ? null : Day(today.AddDays(due.Value)), null, notes, [], "Keep all details.");
        Item[] items = [
            Sample(1, "Send the revised estimate to the client", "To Do", "Host", "atlas", -1),
            Sample(2, "Review the homepage copy", "To Do", "Sara", "studio", 3),
            Sample(3, "Prepare the demo for the team", "In Progress", "Host", "orbit", 0),
            Sample(4, "Test the new sign-in flow", "In Progress", "Marco", "atlas", 1),
            Sample(5, "Confirm the new logo", "Waiting", "Sara", "studio", 2),
            Sample(6, "Collect the final numbers for the report", "Waiting", "Marco", "orbit"),
            Sample(7, "Share the release plan", "Done", "Sara", "atlas", -1),
            Sample(8, "Schedule the next review", "Done", "Host", "orbit")
        ];
        Data Snapshot() => new(items.ToArray(), "Host", ["Host", "Sara", "Marco"],
            new() { ["orbit"] = "Orbit", ["atlas"] = "Atlas", ["studio"] = "Studio" }, null);
        var highlights = Highlights(items, today).ToArray();
        check(highlights.Select(g => g.Name).SequenceEqual(["Overdue", "Due today", "In Progress", "Waiting", "To Do"])
            && highlights.SelectMany(g => g.Items).Distinct().Count() == 6, "widget uses unique open tasks in priority order");
        check(!Highlights([], today).Any(), "empty board has no highlights");
        var large = Enumerable.Range(9, 500).Select(i => Sample(i, $"Review {i}", "Waiting", "Sara", "atlas", -i)).ToArray();
        check(Highlights(large.Concat(items).ToArray(), today).Sum(g => g.Items.Length) == 6 &&
            Highlights(large.Concat(items).ToArray(), today).Count() == 5, "large overdue group does not hide other groups");
        var calls = new List<BoardView.Request>();
        bool conflict = false;
        board.Session.Send = req =>
        {
            calls.Add(req);
            if (req.Action == "save")
            {
                if (conflict) return Task.FromResult(new Data([], "", [], [], "This task changed elsewhere."));
                int index = Array.IndexOf(items, req.Original);
                items[index] = req.Edit! with { Id = req.Original!.Id, Notes = req.Original.Notes, Links = req.Original.Links };
            }
            if (req.Action == "add") items = [.. items, req.Edit! with { Id = "TASK-9" }];
            return Task.FromResult(Snapshot());
        };
        async Task Capture(Window window, string name)
        {
            await Task.Delay(180);
            var view = (Control)window.Content!;
            using var image = new RenderTargetBitmap(new PixelSize((int)view.Bounds.Width, (int)view.Bounds.Height));
            image.Render(view);
            image.Save(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(path))!, name + ".png"), PngBitmapEncoderOptions.Default);
        }
        void CheckTarget(KanbanWindow window, string theme)
        {
            var lane = (Border)window.Lanes.Children[1];
            var before = lane.Background;
            lane.Classes.Add("target");
            var highlighted = lane.Background as ISolidColorBrush;
            lane.Classes.Remove("target");
            check(highlighted is { Color.A: > 0 } && !Equals(highlighted, before) && Equals(lane.Background, before),
                $"{theme} drop target visibly fills and clears");
        }
        void CheckRings(TaskWidget window, string theme)
        {
            var boxes = window.GetVisualDescendants().OfType<CheckBox>().ToArray();
            check(boxes.Length > 0 && boxes.All(box => box.GetVisualDescendants().OfType<Border>()
                .Any(b => b.Name == "Ring" && b.IsEffectivelyVisible && b.Bounds.Width > 0 &&
                    b.BorderThickness.Left >= 1 && b.BorderBrush is ISolidColorBrush { Color.A: > 0 })),
                $"{theme} widget has visible checkbox outlines at 100% scale");
        }
        Application.Current!.RequestedThemeVariant = ThemeVariant.Dark;
        Click(board.OpenBoard);
        var win = host.BoardWindow!;
        Button[] Cards() => win.Lanes.GetVisualDescendants().OfType<Button>().Where(b => b.Tag is Item).ToArray();
        await Capture(win, "kanban");
        CheckTarget(win, "Dark");
        check(win.IsVisible && win.Lanes.Children.Count == 4 && Cards().Length == 8 && calls.All(c => c.Action == "list"),
            "Open board shows all four lanes without writes");
        win.Filter("atlas", "Marco");
        check(Cards().Length == 1 && Cards()[0].Tag as Item == items[3], "project and person filters combine");
        Click(win.Clear);
        win.Search.Text = "report";
        await Task.Delay(100);
        check(Cards().Length == 1 && Cards()[0].Tag as Item == items[5], "board search");
        Click(win.Clear);
        await Task.Delay(140);
        var original = items[0];
        if (OperatingSystem.IsMacOS())
        {
            var card = Cards().Single(b => b.Tag as Item == original);
            var start = card.TranslatePoint(new Point(18, 19), win)!.Value;
            var target = win.Lanes.Children[1].TranslatePoint(new Point(48, 65), win)!.Value;
            studio_test_drag(win.TryGetPlatformHandle()!.Handle, start.X, start.Y, target.X, target.Y);
            await Task.Delay(120);
        }
        else await win.Move(original, "In Progress");
        check(calls.Last().Action == "save" && calls.Last().Original == original &&
            calls.Last().Edit == (original with { Status = "In Progress" }) && !win.Editing,
            "move changes only status and keeps references");
        int before = calls.Count;
        await win.Move(items[0], "In Progress");
        check(calls.Count == before, "same-column drop is a no-op");
        conflict = true;
        await win.Move(items[0], "Done");
        check(win.Notice.IsVisible && items[0].Status == "In Progress" && Cards().Any(c => c.Tag as Item == items[0]),
            "stale drag is rejected without changing the card");
        conflict = false;
        Click(win.Widget);
        var widget = host.WidgetWindow!;
        await Capture(widget, "task-widget");
        CheckRings(widget, "Dark");
        var checks = widget.GetVisualDescendants().OfType<CheckBox>().ToArray();
        check(checks.Length == 6 && checks.Select(c => c.Tag).Distinct().Count() == 6, "widget shows up to six unique tasks");
        conflict = true;
        Click(checks[0]);
        check(items[0].Status != "Done" && checks[0].IsChecked == false, "widget restores the checkbox on conflict");
        conflict = false;
        Click(checks[0]);
        check(items[0].Status == "Done" && board.Summary.Text == "5 open · 3 completed" && win.Summary.Text == "5 open · 3 done",
            "widget completion reaches Today and the board");
        var button = widget.GetVisualDescendants().OfType<Button>().First(b => b.Content is Grid);
        Click(button);
        check(win.Editing && win.Editor.References.Children.Count == 1, "widget opens the linked task in the board editor");
        win.Editor.TaskTitle.Text = "Local edit";
        win.Close();
        check(win.IsVisible && win.Editing, "close cannot discard an unfinished task");
        await board.Session.Refresh();
        check(win.Editor.TaskTitle.Text == "Local edit", "refresh preserves an unsaved edit");
        conflict = true;
        Click(win.Editor.Save);
        check(win.Editing && win.Editor.Error.IsVisible, "failed save keeps the editor open");
        conflict = false;
        Click(win.Editor.Save);
        check(!win.Editing && items.Any(t => t.Title == "Local edit"), "card editor saves after retry");
        win.Filter("atlas", "Host");
        Click(win.Add);
        check(win.Editor.Labels.Text == "atlas" && win.Editor.Assignees.Text == "Host", "add inherits active filters");
        win.Editor.TaskTitle.Text = "Test the new version";
        Click(win.Editor.Save);
        check(items.Length == 9 && calls.Last().Action == "add", "new task uses the shared add command");
        Click(win.Clear);
        Application.Current!.RequestedThemeVariant = ThemeVariant.Light;
        win.Width = 800;
        await Capture(win, "kanban-light");
        await Capture(widget, "task-widget-light");
        CheckTarget(win, "Light");
        CheckRings(widget, "Light");
        items = large;
        await board.Session.Refresh();
        check(Cards().Length == 24, "large board limits the initial number of controls");
        Click(win.Lanes.GetVisualDescendants().OfType<Button>().Single(b => b.Content is string s && s.StartsWith("Show more")));
        check(Cards().Length == 48, "show more extends the lane");
        items = [];
        await board.Session.Refresh();
        check(Cards().Length == 0 && !widget.GetVisualDescendants().OfType<CheckBox>().Any(), "empty board clears both views");
        widget.Close();
        win.Close();
        check(host.WidgetWindow == null && host.BoardWindow == null, "closing task windows releases them");
    }
}
