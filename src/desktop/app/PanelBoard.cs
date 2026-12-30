using Avalonia.Controls;

namespace Notchscribe.Desktop;

internal sealed partial class PanelHost
{
    internal KanbanWindow? BoardWindow { get; private set; }
    internal TaskWidget? WidgetWindow { get; private set; }

    void OpenBoard() => ShowBoard(null);

    void ShowBoard(BoardView.Item? item)
    {
        if (closing) return;
        Hide();
        if (BoardWindow == null)
        {
            BoardWindow = new KanbanWindow(Panel.Board.Session, new KanbanOrder(real ? KanbanOrder.FileFor(preferences.Tasks) : null));
            BoardWindow.Closed += (_, _) => BoardWindow = null;
            BoardWindow.WidgetRequested += () => ShowWidget(true);
            BoardWindow.Show();
        }
        if (BoardWindow.WindowState == WindowState.Minimized) BoardWindow.WindowState = WindowState.Normal;
        BoardWindow.Activate();
        if (item != null) BoardWindow.Edit(item);
        if (!Panel.Board.Session.Busy && !BoardWindow.Editing) _ = Panel.Board.Session.Refresh();
    }

    void ShowWidget(bool activate)
    {
        if (WidgetWindow == null)
        {
            WidgetWindow = new TaskWidget(Panel.Board.Session, ShowBoard, preferences.Glass);
            WidgetWindow.Closed += (_, _) => WidgetWindow = null;
            WidgetWindow.Show();
        }
        if (activate) WidgetWindow.Activate();
        if (!Panel.Board.Session.Busy) _ = Panel.Board.Session.Refresh();
    }
}
