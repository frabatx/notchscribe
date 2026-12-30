using System.Text.Json;
using static Notchscribe.Desktop.BoardTasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;

namespace Notchscribe.Desktop;

public partial class BoardView : UserControl
{
    internal record Item(string Id, string Title, string Status, string[] Assignees, string[] Labels, string Created,
        string? Updated, string? Due, string? Priority, string[] Notes, string[] Links, string Description);
    internal record Data(Item[] Tasks, string Owner, string[] People, Dictionary<string, string> Projects, string? Error);
    internal record Request(string Action, Item? Original = null, Item? Edit = null);
    internal BoardSession Session { get; }
    readonly bool editorOnly;
    internal event Action? EditorClosed;
    internal event Action? BoardRequested;
    Data? data;
    Item? original;
    int limit = 30;
    string filter = "Open", column = "", priority = "";
    internal bool Busy { get; private set; }
    internal event Action? Idle;
    internal event Action? Editing;

    public BoardView() : this(null) { }

    internal BoardView(BoardSession? session)
    {
        editorOnly = session != null;
        Session = session ?? new();
        InitializeComponent();
        OpenBoard.Click += (_, _) => BoardRequested?.Invoke();
        if (!editorOnly) Session.Changed += Receive;
        Refresh.Click += (_, _) => Reload();
        New.Click += (_, _) => EditTask(null);
        Search.TextChanged += (_, _) => { limit = 30; Draw(); };
        Filter.Click += (_, _) => Menu(Filter, ["Open", "Mine", "Due today", "Overdue", "To Do", "In Progress", "Waiting", "Done", "All"], value =>
        {
            filter = value;
            Filter.Content = value + " ▾";
            limit = 30;
            Draw();
        });
        More.Click += (_, _) => { limit += 30; Draw(); };
        Status.Click += (_, _) => Menu(Status, Columns, SetColumn);
        Priority.Click += (_, _) => Menu(Priority, ["None", "Low", "Medium", "High"], value =>
            SetPriority(value == "None" ? null : value.ToLowerInvariant()));
        Who.Click += (_, _) => Menu(Who, data!.People, name =>
        {
            Assignees.Text = name;
            if (!editorOnly && original == null && column is "To Do" or "Waiting") SetColumn(name == data.Owner ? "To Do" : "Waiting");
        });
        Project.Click += (_, _) => Choices.Show(Project, data!.Projects.OrderBy(p => p.Value)
            .Select(p => (p.Value, (Action)(() => Labels.Text = p.Key))));
        When.Click += (_, _) => Menu(When, ["Today", "Tomorrow", "In a week", "No due date"], value =>
            Due.Text = value == "No due date" ? "" : Day(DateTime.Today.AddDays(value switch { "Today" => 0, "Tomorrow" => 1, _ => 7 })));
        Cancel.Click += (_, _) => CancelEdit();
        Save.Click += (_, _) => SaveTask();
        New.IsEnabled = false;
    }

    static void Menu(Button source, IEnumerable<string> values, Action<string> select) =>
        Choices.Show(source, values.Select(value => (value, (Action)(() => select(value)))));
    static string[] Values(TextBox field) => (field.Text ?? "").Split(',',
        StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Distinct().ToArray();

    void Receive(Data next)
    {
        if (Busy || Form.IsVisible) return;
        data = next;
        New.IsEnabled = next.Error == null;
        Message(next.Error);
        Draw();
    }

    internal void Reload()
    {
        if (!Busy && !Form.IsVisible) Submit(new("list"));
    }

    void Message(string? text)
    {
        Error.Text = text;
        Error.IsVisible = !string.IsNullOrEmpty(text);
    }

    async void Submit(Request request)
    {
        if (Busy) return;
        Busy = true;
        Message(null);
        IsEnabled = false;
        try
        {
            var next = await Session.Run(request);
            if (next.Error != null)
            {
                if (request.Action == "list") { data = next; New.IsEnabled = false; }
                Message(next.Error);
                return;
            }
            data = next;
            Form.IsVisible = false;
            if (editorOnly) { EditorClosed?.Invoke(); return; }
            OpenBoard.IsVisible = List.IsVisible = New.IsVisible = Refresh.IsVisible = New.IsEnabled = true;
            Heading.Text = "Today";
            if (request.Action == "add")
            {
                filter = "All";
                Filter.Content = "All ▾";
                Search.Text = "";
            }
        }
        catch (Exception) { Message("Cannot reach the local board. Refresh to check the latest tasks."); }
        finally
        {
            IsEnabled = true;
            Busy = false;
            Draw();
            Idle?.Invoke();
        }
    }

    internal bool CancelEdit()
    {
        if (!Form.IsVisible || Busy) return false;
        Form.IsVisible = false;
        if (editorOnly) { EditorClosed?.Invoke(); return true; }
        OpenBoard.IsVisible = List.IsVisible = New.IsVisible = Refresh.IsVisible = true;
        Heading.Text = "Today";
        Reload();
        return true;
    }

    internal record Proposal(Item Task, string[] Questions);
    internal record Suggestion(Item Original, string Why, string Proof);
    List<Suggestion> suggestions = [];
    void DrawSuggestions()
    {
        Proposals.Children.Clear();
        foreach (var proposal in suggestions)
        {
            var task = proposal.Original;
            if (data?.Tasks.Any(t => t.Id == task.Id && t.Title == task.Title && t.Status != "Done") != true) continue;
            var content = new StackPanel { Spacing = 5 };
            content.Children.Add(new TextBlock { Text = task.Title, TextWrapping = TextWrapping.Wrap, FontWeight = FontWeight.Medium });
            var proof = new TextBlock { Text = proposal.Why + " " + proposal.Proof, TextWrapping = TextWrapping.Wrap };
            proof.Classes.Add("small");
            content.Children.Add(proof);
            var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Spacing = 6 };
            var keep = new Button { Content = "Keep open" };
            keep.Click += (_, _) => { suggestions.Remove(proposal); DrawSuggestions(); };
            var close = new Button { Content = "Close task" };
            close.Click += (_, _) => Submit(new("save", task, task with {
                Status = "Done", Description = (task.Description + "\n\n" + Day(DateTime.Today) + " · " + proposal.Why).Trim()
            }));
            buttons.Children.Add(keep);
            buttons.Children.Add(close);
            content.Children.Add(buttons);
            var card = new Border { Child = content };
            card.Classes.Add("card");
            Proposals.Children.Add(card);
        }
    }
    string provider = "";
    internal bool CanCheck => !Busy && !Form.IsVisible && !string.IsNullOrEmpty(provider);
    internal Func<bool>? CheckOpen;
    internal void Attach(IReviewService service)
    {
        CheckBoard.Click += (_, _) =>
        {
            CheckDisclosure.Text = $"Send your name, open task summaries with assignees and approved Desktop notes from calls in the last seven days to {provider}. Review each proposed closure before applying it.";
            CheckPanel.IsVisible = !CheckPanel.IsVisible;
        };
        CheckOpen = () =>
        {
            if (!CanCheck || !service.CanGenerate) return false;
            CheckPanel.IsVisible = false;
            Busy = true;
            IsEnabled = false;
            Message($"Checking open tasks with {provider}…");
            service.Send("checkTasks", "");
            return true;
        };
        CheckNow.Click += (_, _) => CheckOpen();
        service.Changed += (_, state, text) =>
        {
            if (state == "provider")
            {
                provider = text;
                CheckPanel.IsVisible = false;
                if (IsVisible) Reload();
            }
            if (state is not ("taskFailed" or "taskPrepared" or "boardChecked")) return;
            IsEnabled = true;
            Busy = false;
            if (state == "taskFailed") Message(text);
            else if (state == "boardChecked")
            {
                suggestions = JsonSerializer.Deserialize<List<Suggestion>>(text, JsonSerializerOptions.Web)!;
                DrawSuggestions();
                Message(suggestions.Count == 0 ? "No closures suggested." : "Check the evidence before closing a task.");
            }
            else
            {
                var proposal = JsonSerializer.Deserialize<Proposal>(text, JsonSerializerOptions.Web)!;
                TaskTitle.Text = proposal.Task.Title;
                if (Assignees.Text == data!.Owner && proposal.Task.Assignees.Length > 0)
                    Assignees.Text = string.Join(", ", proposal.Task.Assignees);
                if (string.IsNullOrWhiteSpace(Labels.Text)) Labels.Text = string.Join(", ", proposal.Task.Labels);
                if (string.IsNullOrWhiteSpace(Due.Text)) Due.Text = proposal.Task.Due;
                if (column == "To Do" && !Values(Assignees).Contains(data.Owner)) SetColumn("Waiting");
                Message(proposal.Questions.Length == 0 ? "Review the proposed details before saving." :
                    string.Join("\n", proposal.Questions));
            }
            Idle?.Invoke();
        };
        Ask.Click += (_, _) =>
        {
            if (Busy || original != null) return;
            if (string.IsNullOrWhiteSpace(TaskTitle.Text)) { Message("Enter a task first."); return; }
            IsEnabled = false;
            Busy = true;
            Message($"Asking {provider}…");
            service.Send("quickTask", "", JsonSerializer.Serialize(new
            {
                title = TaskTitle.Text.Trim(), person = Assignees.Text == data!.Owner ? null : Assignees.Text,
                project = Labels.Text, due = Due.Text
            }));
        };
    }

    void SetColumn(string value) { column = value; Status.Content = value + " ▾"; }
    void SetPriority(string? value) { priority = value ?? ""; Priority.Content = (value ?? "None") + " ▾"; }

    internal void ShowCloseHint()
    {
        if (!Busy) Message("Save or cancel this task before closing the board.");
        TaskTitle.Focus();
    }

    internal void OpenEditor(Data snapshot, Item? task, string status, string? project, string? assignee)
    {
        data = snapshot;
        EditTask(task);
        if (task != null) return;
        SetColumn(status);
        Labels.Text = project;
        Assignees.Text = assignee ?? snapshot.Owner;
    }

    internal void EditTask(Item? task)
    {
        if (data == null || Busy) return;
        Message(null);
        original = task;
        Form.IsVisible = true;
        OpenBoard.IsVisible = List.IsVisible = New.IsVisible = Refresh.IsVisible = false;
        Heading.Text = task == null ? "New task" : "Edit " + task.Id;
        Summary.Text = task == null ? "Review before adding to your local board" : "Created " + task.Created;
        Prepare.IsVisible = task == null && provider != "";
        Explain.Text = $"Suggest sends the title, assignees, project, date, your name and project map names, people and keywords to {provider}.";
        TaskTitle.Text = task?.Title ?? "";
        SetColumn(task?.Status ?? Columns[0]);
        SetPriority(task?.Priority);
        Assignees.Text = task == null ? data.Owner : string.Join(", ", task.Assignees);
        Labels.Text = string.Join(", ", task?.Labels ?? []);
        Project.IsEnabled = data.Projects.Count != 0;
        Due.Text = task?.Due;
        Details.Text = task?.Description;
        References.Children.Clear();
        foreach (var location in task?.Notes ?? [])
            if (Path.IsPathFullyQualified(location) && Path.GetExtension(location).Equals(".md", StringComparison.OrdinalIgnoreCase))
                Link("Open " + Path.GetFileName(location), location, null);
        foreach (var location in task?.Links ?? [])
            if (Uri.TryCreate(location, UriKind.Absolute, out var uri) && uri.Scheme == "https")
                Link("Open " + uri.Host, location, uri);
        int count = References.Children.Count;
        ReferenceCount.IsVisible = References.IsVisible = count > 0;
        ReferenceCount.Text = count == 1 ? "1 reference" : $"{count} references";
        Editing?.Invoke();
        TaskTitle.Focus();
    }

    void Link(string title, string location, Uri? uri)
    {
        var open = new Button { Content = new TextBlock { Text = title, TextTrimming = TextTrimming.CharacterEllipsis } };
        open.Classes.Add("mini");
        ToolTip.SetTip(open, location);
        open.Click += async (_, _) =>
        {
            if (TopLevel.GetTopLevel(this) is not { } top) return;
            try
            {
                if (uri != null && await top.Launcher.LaunchUriAsync(uri)) return;
                if (uri == null && await top.StorageProvider.TryGetFileFromPathAsync(location) is { } file &&
                    await top.Launcher.LaunchFileAsync(file)) return;
            }
            catch (Exception) { }
            Message("Could not open this reference.");
        };
        References.Children.Add(open);
    }

    void SaveTask()
    {
        if (string.IsNullOrWhiteSpace(TaskTitle.Text)) { Message("Enter a task title."); return; }
        var edit = new Item("", TaskTitle.Text.Trim(), column, Values(Assignees), Values(Labels), "", null,
            string.IsNullOrWhiteSpace(Due.Text) ? null : Due.Text.Trim(), priority == "" ? null : priority,
            [], [], Details.Text ?? "");
        Submit(new(original == null ? "add" : "save", original, edit));
    }

    void Draw()
    {
        if (data == null || Form.IsVisible || editorOnly) return;
        Sections.Children.Clear();
        var today = Day(DateTime.Today);
        var tasks = data.Tasks;
        int done = tasks.Count(t => t.Status == "Done");
        Progress.Maximum = Math.Max(1, tasks.Length);
        Progress.Value = done;
        Summary.Text = $"{tasks.Length - done} open · {done} completed";
        ReviewBoard.IsVisible = provider != "" && done < tasks.Length;
        DrawSuggestions();
        var search = Search.Text?.Trim() ?? "";
        bool Matches(Item task)
        {
            if (!BoardTasks.Matches(data, task, search)) return false;
            return filter switch
            {
                "All" => true,
                "To Do" or "In Progress" or "Done" or "Waiting" => task.Status == filter,
                "Mine" => task.Status != "Done" && task.Assignees.Contains(data.Owner, StringComparer.OrdinalIgnoreCase),
                "Due today" => task.Status != "Done" && task.Due == today,
                "Overdue" => task.Status != "Done" && task.Due != null && string.CompareOrdinal(task.Due, today) < 0,
                _ => task.Status != "Done"
            };
        }
        var matched = tasks.Reverse().Where(Matches).OrderBy(t => t.Status == "Done")
            .ThenBy(t => t.Due ?? "9999").ThenByDescending(t => t.Priority == "high").ToArray();
        More.IsVisible = matched.Length > limit;
        if (matched.Length == 0) Sections.Children.Add(new TextBlock { Text = "No tasks here." });
        foreach (var group in matched.Take(limit).GroupBy(t => t.Status))
        {
            var stack = new StackPanel { Spacing = 4 };
            var header = new TextBlock { Text = group.Key };
            header.Classes.Add("section");
            stack.Children.Add(header);
            var card = new Border { Child = stack };
            card.Classes.Add("card");
            Sections.Children.Add(card);
            foreach (var task in group)
            {
                var row = new Grid { ColumnDefinitions = new("Auto,*,Auto"), ColumnSpacing = 6 };
                var check = new CheckBox { IsChecked = task.Status == "Done", VerticalAlignment = VerticalAlignment.Center };
                check.Classes.Add("task");
                ToolTip.SetTip(check, task.Status == "Done" ? "Reopen" : "Complete");
                check.IsCheckedChanged += (_, _) => Submit(new("save", task,
                    task with { Status = task.Status == "Done" ? "To Do" : "Done" }));
                var label = new StackPanel { Spacing = 2 };
                label.Children.Add(new TextBlock { Text = task.Title, TextWrapping = TextWrapping.Wrap, MaxLines = 3,
                    TextTrimming = TextTrimming.CharacterEllipsis });
                var meta = task.Assignees.Select(name => name == data.Owner ? "You" : name)
                    .Concat(task.Labels.Select(tag => data.Projects.GetValueOrDefault(tag, tag)));
                var detail = new TextBlock { Text = (task.Priority == "high" ? "↑ " : "") + string.Join(" · ", meta),
                    TextTrimming = TextTrimming.CharacterEllipsis };
                detail.Classes.Add("small");
                label.Children.Add(detail);
                var edit = new Button { Content = label, HorizontalAlignment = HorizontalAlignment.Stretch,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new Thickness(1, 3) };
                edit.Classes.Add("flat");
                edit.Click += (_, _) => EditTask(task);
                Grid.SetColumn(edit, 1);
                var due = new TextBlock { Text = task.Due == today ? "Today" : task.Due, VerticalAlignment = VerticalAlignment.Center };
                due.Classes.Add("small");
                if (task.Status != "Done" && task.Due != null && string.CompareOrdinal(task.Due, today) <= 0) due.Classes.Add("due");
                Grid.SetColumn(due, 2);
                row.Children.Add(check);
                row.Children.Add(edit);
                row.Children.Add(due);
                stack.Children.Add(row);
            }
        }
    }
}
