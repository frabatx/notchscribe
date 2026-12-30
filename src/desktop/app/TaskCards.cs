using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using static Notchscribe.Desktop.BoardView;
using static Notchscribe.Desktop.BoardTasks;

namespace Notchscribe.Desktop;

internal static class TaskCards
{
    internal static TextBlock Text(string text, double size = 11, string color = "Second", bool bold = false)
    {
        var label = new TextBlock { Text = text, FontSize = size, TextTrimming = TextTrimming.CharacterEllipsis,
            FontWeight = bold ? FontWeight.SemiBold : FontWeight.Normal };
        label.Bind(TextBlock.ForegroundProperty, label.GetResourceObservable(color));
        return label;
    }

    internal static Glyph Icon(string name, string color = "Accent", int size = 14)
    {
        var glyph = new Glyph { Kind = name, Width = size, Height = size };
        glyph.Bind(Glyph.ForegroundProperty, glyph.GetResourceObservable(color));
        return glyph;
    }

    static Grid Row(Control left, Control right, bool stretchRight = false)
    {
        var grid = new Grid { ColumnDefinitions = new(stretchRight ? "Auto,*" : "*,Auto"), ColumnSpacing = 6 };
        Grid.SetColumn(right, 1);
        grid.Children.Add(left);
        grid.Children.Add(right);
        return grid;
    }

    static string People(Data data, Item task) => task.Assignees.Length == 0 ? "Unassigned" :
        string.Join(", ", task.Assignees.Select(name => name == data.Owner ? "You" : name));

    static string Projects(Data data, Item task) =>
        string.Join(", ", task.Labels.Select(tag => data.Projects.GetValueOrDefault(tag, tag)));

    static Control Due(Item task, DateTime today)
    {
        if (task.Status == "Done") return Row(Icon("check", "Good", 12), Text("Done", 10.5, "Good"));
        if (task.Due == null) return new Border();
        string color = Late(task, Day(today)) ? "Signal" : task.Due == Day(today) ? "Accent" : "Second";
        var due = Text(DueText(task.Due, today), 10.5, color);
        ToolTip.SetTip(due, task.Due);
        return due;
    }

    internal static Button Ticket(Data data, Item task, DateTime today)
    {
        bool done = task.Status == "Done";
        var title = Text(task.Title, 12.5, done ? "Second" : "Ink", true);
        title.TextWrapping = TextWrapping.Wrap;
        title.MaxLines = 3;
        if (done) title.TextDecorations = TextDecorations.Strikethrough;
        var project = Text(task.Labels.Length > 0 ? Projects(data, task) : "No project", 10.5);
        var tag = Row(Icon("folder", "Accent", 13), project, true);
        var body = new StackPanel { Spacing = 8 };
        body.Children.Add(Row(tag, Text(task.Id, 10)));
        body.Children.Add(title);
        var references = task.Notes.Length + task.Links.Length;
        var info = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
        if (task.Priority == "high") info.Children.Add(Text("High", 10.5, "MutedMic", true));
        if (references > 0)
        {
            info.Children.Add(Icon("note", "Accent", 12));
            info.Children.Add(Text(references == 1 ? "1 reference" : $"{references} references", 10.5));
        }
        if (info.Children.Count > 0) body.Children.Add(info);
        var names = People(data, task);
        var initials = Text(System.Globalization.StringInfo.GetNextTextElement(names).ToUpperInvariant(), 10, "SelectionInk", true);
        initials.HorizontalAlignment = HorizontalAlignment.Center;
        var avatar = new Border { CornerRadius = new(10), Width = 20, Height = 20, Child = initials };
        avatar.Bind(Border.BackgroundProperty, avatar.GetResourceObservable("SelectionFill"));
        var owner = Row(avatar, Text(names, 10.5), true);
        body.Children.Add(Row(owner, Due(task, today)));
        var button = new Button { Content = body, Tag = task };
        button.Classes.Add("ticket");
        AutomationProperties.SetName(button, $"{task.Id} · {task.Title} · {names} · {task.Status} · {task.Due}");
        ToolTip.SetTip(button, new TextBlock { Text = task.Title + "\n" + names, MaxWidth = 350, TextWrapping = TextWrapping.Wrap });
        return button;
    }

    internal static Button Compact(Data data, Item task, DateTime today)
    {
        var title = Text(task.Title, 12, "Ink");
        var meta = string.Join(" · ", new[] { Projects(data, task), People(data, task) }.Where(s => s.Length > 0));
        var lines = new StackPanel { Children = { title, Text(meta, 10) } };
        var button = new Button { Content = Row(lines, Due(task, today)), HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new(4, 3) };
        button.Classes.Add("flat");
        AutomationProperties.SetName(button, $"Edit {task.Id} · {task.Title}");
        ToolTip.SetTip(button, new TextBlock { Text = task.Title, MaxWidth = 340, TextWrapping = TextWrapping.Wrap });
        return button;
    }
}
