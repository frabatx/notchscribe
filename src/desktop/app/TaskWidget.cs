using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Styling;
using static Notchscribe.Desktop.BoardView;
using static Notchscribe.Desktop.TaskCards;

namespace Notchscribe.Desktop;

// A small desktop window on both platforms. It follows the same board session
// as Today and Kanban and never starts a second polling timer.
internal sealed class TaskWidget : Window
{
    readonly BoardSession session;
    readonly Action<Item?> open;
    readonly StackPanel rows = new() { Spacing = 2 };
    readonly TextBlock notice = Text("", 11, "Signal");
    readonly Border surface;
    IDisposable? background;
    bool saving;

    internal TaskWidget(BoardSession session, Action<Item?> open, bool glass)
    {
        this.session = session;
        this.open = open;
        Title = "Notchscribe · Tasks";
        ShowActivated = false;
        Width = 346;
        MaxHeight = 530;
        SizeToContent = SizeToContent.Height;
        CanResize = false;
        ShowInTaskbar = false;
        WindowDecorations = WindowDecorations.None;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Background = Brushes.Transparent;
        var boardButton = new Button { Content = Text("Open board", 11.5, "Accent") };
        boardButton.Classes.Add("flat");
        boardButton.Click += (_, _) => this.open(null);
        var close = new Button { Content = Icon("close", "Second") };
        close.Classes.Add("flat");
        AutomationProperties.SetName(close, "Close widget");
        close.Click += (_, _) => Close();
        var handle = new Grid { ColumnDefinitions = new("Auto,*"), ColumnSpacing = 7, Background = Brushes.Transparent };
        handle.Children.Add(Icon("wave", "Accent", 18));
        var title = Text("notchscribe", 14, "Ink", true);
        Grid.SetColumn(title, 1);
        handle.Children.Add(title);
        handle.PointerPressed += (_, e) =>
        {
            if (e.GetCurrentPoint(handle).Properties.IsLeftButtonPressed) BeginMoveDrag(e);
        };
        Grid.SetColumn(boardButton, 1);
        Grid.SetColumn(close, 2);
        var header = new Grid { ColumnDefinitions = new("*,Auto,Auto"), ColumnSpacing = 4,
            Children = { handle, boardButton, close } };
        notice.TextWrapping = TextWrapping.Wrap;
        var scroll = new ScrollViewer { Content = rows, HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled };
        Grid.SetRow(notice, 1);
        Grid.SetRow(scroll, 2);
        surface = new Border
        {
            Padding = new(14, 11, 14, 14), CornerRadius = new(10), BorderThickness = new(0.5),
            Child = new Grid { RowDefinitions = new("Auto,Auto,*"), Children = { header, notice, scroll } }
        };
        surface.Bind(Border.BorderBrushProperty, surface.GetResourceObservable("Line"));
        Content = surface;
        TransparencyLevelHint = !glass || OperatingSystem.IsMacOS() ? [WindowTransparencyLevel.Transparent]
            : [WindowTransparencyLevel.AcrylicBlur, WindowTransparencyLevel.Blur, WindowTransparencyLevel.Transparent];
        void Material()
        {
            bool blur = glass && (ActualTransparencyLevel == WindowTransparencyLevel.AcrylicBlur ||
                ActualTransparencyLevel == WindowTransparencyLevel.Blur);
            if (glass && OperatingSystem.IsMacOS() && TryGetPlatformHandle() is { Handle: not 0 } handle)
                blur = Mac.studio_sidebar(handle.Handle, ActualThemeVariant == ThemeVariant.Dark ? 1 : 0) != 0;
            background?.Dispose();
            background = surface.Bind(Border.BackgroundProperty, surface.GetResourceObservable(blur ? "SidebarGlass" : "Surface"));
        }
        Opened += (_, _) => Material();
        ActualThemeVariantChanged += (_, _) => { if (IsVisible) Material(); };
        KeyDown += (_, e) => { if (e.Key == Key.Escape) Close(); };
        session.Changed += Draw;
        Closed += (_, _) => { session.Changed -= Draw; background?.Dispose(); };
        Draw(session.Current);
    }

    void Message(string? error)
    {
        notice.IsVisible = error != null;
        notice.Text = error;
    }

    void Draw(Data? snapshot)
    {
        Message(snapshot?.Error);
        rows.Children.Clear();
        if (snapshot == null) { rows.Children.Add(Text("Loading tasks…")); return; }
        if (snapshot.Error != null) return;
        var today = DateTime.Today;
        foreach (var group in BoardTasks.Highlights(snapshot.Tasks, today))
        {
            var heading = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7, Margin = new(4, 8, 0, 0) };
            heading.Children.Add(Text(group.Name, 11, group.Color, true));
            heading.Children.Add(Text(group.Total.ToString(), 10.5));
            rows.Children.Add(heading);
            foreach (var task in group.Items)
            {
                var check = new CheckBox { VerticalAlignment = VerticalAlignment.Center, Tag = task };
                check.Classes.Add("task");
                AutomationProperties.SetName(check, "Complete " + task.Title);
                ToolTip.SetTip(check, "Complete");
                check.Click += async (_, _) =>
                {
                    if (saving) return;
                    saving = true;
                    rows.IsEnabled = false;
                    try
                    {
                        var result = await session.Move(task, "Done");
                        if (result.Error != null) { check.IsChecked = false; Message(result.Error); }
                    }
                    finally { saving = false; rows.IsEnabled = true; }
                };
                var link = Compact(snapshot, task, today);
                link.Click += (_, _) => open(task);
                Grid.SetColumn(link, 1);
                rows.Children.Add(new Grid { ColumnDefinitions = new("Auto,*"), Children = { check, link } });
            }
        }
        if (rows.Children.Count == 0) rows.Children.Add(Text("No open tasks"));
    }
}
