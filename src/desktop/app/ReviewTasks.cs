using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;

namespace Notchscribe.Desktop;

public partial class ReviewView
{
    internal record NewAction(string Title, string? Person, string? Due, string? Quote);
    internal record Closure(BoardView.Item Original, string? Why);
    internal record Actions(NewAction[] Tasks, Closure[] Closes, string? Project);

    sealed class Toggle<T>(T value, bool selected = false)
    {
        public T Value = value;
        public bool Selected = selected;
    }

    sealed class TaskForm
    {
        public bool Expanded;
        public string? Project;
        public readonly List<Toggle<NewAction>> Adds = [];
        public readonly List<Toggle<Closure>> Closes = [];
        public void Offer(Actions actions)
        {
            if (Project != null && Project != actions.Project) Adds.Clear();
            Project = actions.Project;
            Closes.Clear();
            Closes.AddRange(actions.Closes.Select(t => new Toggle<Closure>(t)));
            foreach (var task in actions.Tasks)
                if (!Adds.Any(t => t.Value.Title == task.Title && t.Value.Person == task.Person))
                    Adds.Add(new(task));
        }

        public Actions? Selected()
        {
            var add = Adds.Where(t => t.Selected).Select(t => t.Value).ToArray();
            var close = Closes.Where(t => t.Selected).Select(t => t.Value).ToArray();
            return add.Length + close.Length == 0 ? null : new Actions(add, close, Project);
        }
    }

    void SetUpTasks()
    {
        ToggleTasks.Click += (_, _) =>
        {
            Form.Tasks.Expanded = !Form.Tasks.Expanded;
            RenderTasks(Form);
        };
        FindTasks.Click += (_, _) =>
        {
            TaskDisclosure.Text = $"Asking {provider}…";
            SendChoice("tasks");
        };
        AddAction.Click += (_, _) =>
        {
            Form.Tasks.Adds.Add(new(new NewAction("", null, null, null), true));
            ScheduleEdits();
            RenderTasks(Form);
            TaskRows.Children.LastOrDefault()?.BringIntoView();
        };
    }

    void UpdateCount(TaskForm form)
    {
        var add = form.Adds.Count(t => t.Selected);
        var close = form.Closes.Count(t => t.Selected);
        TaskCount.Text = add + close > 0 ? $"On save · {add} new · {close} to close" :
            form.Project != null && form.Adds.Count + form.Closes.Count == 0 ? "No tasks suggested." : "No tasks selected";
    }

    void RenderTasks(RouteForm item)
    {
        var form = item.Tasks;
        TaskSection.IsVisible = item.Options != null && !item.Editing;
        TaskDetails.IsVisible = form.Expanded;
        ToggleTasks.Content = form.Expanded ? "Hide tasks" : "Review tasks…";
        TaskDisclosure.IsVisible = FindTasks.IsVisible = service?.CanGenerate == true;
        TaskDisclosure.Text = $"Suggest sends the draft and this project’s open tasks, including assignees, to {provider}. Only checked rows change Today when you save.";
        TaskRows.Children.Clear();
        UpdateCount(form);
        if (!form.Expanded) return;
        foreach (var row in form.Closes)
        {
            var task = row.Value.Original;
            var check = new CheckBox { IsChecked = row.Selected, Content = new TextBlock
                { Text = $"Close {task.Id} · {task.Title}", TextWrapping = TextWrapping.Wrap } };
            check.IsCheckedChanged += (_, _) => { row.Selected = check.IsChecked == true; UpdateCount(form); };
            TaskRows.Children.Add(check);
            if (!string.IsNullOrEmpty(row.Value.Why)) TaskRows.Children.Add(Evidence(row.Value.Why));
        }
        foreach (var row in form.Adds)
        {
            var stack = new StackPanel { Spacing = 3 };
            var title = new TextBox { Text = row.Value.Title, PlaceholderText = "Task title" };
            title.TextChanging += (_, _) => { row.Value = row.Value with { Title = title.Text?.Trim() ?? "" }; ScheduleEdits(); };
            var check = new CheckBox { IsChecked = row.Selected, VerticalAlignment = VerticalAlignment.Center };
            ToolTip.SetTip(check, "Add this task on save");
            check.IsCheckedChanged += (_, _) => { row.Selected = check.IsChecked == true; UpdateCount(form); };
            var header = new Grid { ColumnDefinitions = new("Auto,*"), ColumnSpacing = 4 };
            Grid.SetColumn(title, 1);
            header.Children.Add(check);
            header.Children.Add(title);
            stack.Children.Add(header);
            var fields = new Grid { ColumnDefinitions = new("*,125"), ColumnSpacing = 5 };
            var person = new TextBox { Text = row.Value.Person, PlaceholderText = "Who (default you)" };
            person.TextChanging += (_, _) => { row.Value = row.Value with { Person = person.Text?.Trim() }; ScheduleEdits(); };
            var due = new TextBox { Text = row.Value.Due, PlaceholderText = "YYYY-MM-DD" };
            due.TextChanging += (_, _) => { row.Value = row.Value with { Due = string.IsNullOrWhiteSpace(due.Text) ? null : due.Text.Trim() }; ScheduleEdits(); };
            Grid.SetColumn(due, 1);
            fields.Children.Add(person);
            fields.Children.Add(due);
            stack.Children.Add(fields);
            if (!string.IsNullOrEmpty(row.Value.Quote)) stack.Children.Add(Evidence(row.Value.Quote));
            TaskRows.Children.Add(stack);
        }
    }

    static TextBlock Evidence(string text)
    {
        var block = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap, MaxLines = 3,
            TextTrimming = TextTrimming.CharacterEllipsis };
        block.Classes.Add("small");
        ToolTip.SetTip(block, text);
        return block;
    }
}
