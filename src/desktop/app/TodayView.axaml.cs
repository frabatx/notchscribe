using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;

namespace Notchscribe.Desktop;

public partial class TodayView : UserControl
{
    readonly List<CheckBox> tasks = [];
    readonly HashSet<(string, string)> fromCall = [];
    public TodayView()
    {
        InitializeComponent();
        Reset(null, null);
    }

    private void Reset(object? sender, RoutedEventArgs? e)
    {
        Mine.Children.Clear();
        Others.Children.Clear();
        tasks.Clear();
        fromCall.Clear();
        Add("Review the launch checklist", "Project Alfa", "Today");
        Add("Send the design notes", "Studio North", "Today");
        Add("Prepare the weekly sync", "Project Alfa", "Today", done: true);
        Add("Send the test credentials", "Project Alfa", "Giulia", waiting: true);
        Add("Approve the new mockups", "Studio North", "Marco", waiting: true);
    }

    public void Receive(FollowUp[] selected, string project)
    {
        foreach (var task in selected)
        {
            if (!fromCall.Add((task.Key, project))) continue;
            Add(task.Title, project, task.Assignee ?? "Today", waiting: task.Assignee != null, top: true);
        }
    }

    private void Add(string task, string project, string label, bool waiting = false, bool done = false, bool top = false)
    {
        var row = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto,Auto"), ColumnSpacing = 7, MinHeight = 21 };
        var body = new TextBlock { Text = task, TextWrapping = TextWrapping.Wrap };
        var caption = new TextBlock { Text = project, TextTrimming = TextTrimming.CharacterEllipsis };
        caption.Classes.Add("small");
        caption.MaxWidth = 86;
        Grid.SetColumn(caption, 1);
        row.Children.Add(caption);
        var check = new CheckBox { Content = body, IsChecked = done, HorizontalAlignment = HorizontalAlignment.Stretch };
        var state = new TextBlock { VerticalAlignment = VerticalAlignment.Center, FontSize = 11, FontWeight = FontWeight.Medium };
        Grid.SetColumn(state, 2);
        row.Children.Add(check);
        row.Children.Add(state);
        void Refresh()
        {
            var completed = check.IsChecked == true;
            state.Text = completed ? "Done" : label;
            state.Classes.Set("completed", completed);
            state.Classes.Set("waiting", !completed && waiting);
            state.Classes.Set("due", !completed && !waiting);
            var n = tasks.Count(t => t.IsChecked == true);
            Completed.Maximum = tasks.Count;
            Completed.Value = n;
            Progress.Text = $"{n} of {tasks.Count} tasks completed";
        }
        tasks.Add(check);
        check.IsCheckedChanged += (_, _) => Refresh();
        Refresh();
        var rows = waiting ? Others.Children : Mine.Children;
        if (top) rows.Insert(0, row);
        else rows.Add(row);
    }

    private void EnableAdd(object? sender, TextChangedEventArgs e)
    {
        if (AddButton != null) AddButton.IsEnabled = !string.IsNullOrWhiteSpace(NewTask.Text);
    }

    private void AddTask(object? sender, RoutedEventArgs e)
    {
        if (string.IsNullOrWhiteSpace(NewTask.Text)) return;
        Add(NewTask.Text.Trim(), "Personal", "Today", top: true);
        NewTask.Text = "";
    }

    private void OnEnter(object? sender, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        e.Handled = true;
        AddTask(sender, e);
    }
}
