using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.VisualTree;

namespace Notchscribe.Desktop;

public partial class KanbanWindow
{
    // Keep this gesture inside the window. Task text and references never enter
    // the platform clipboard or a drag payload readable by another application.
    sealed record Gesture(IPointer Pointer, Point Start, Button Card, BoardView.Item Task);
    Gesture? drag;

    void AttachDrag()
    {
        AddHandler(PointerPressedEvent, (_, e) =>
        {
            if (drag != null || saving || Editing || !e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) return;
            if (e.Source is Visual v && v.GetSelfAndVisualAncestors().OfType<Button>().FirstOrDefault()
                is { Tag: BoardView.Item task } card && card.Classes.Contains("ticket"))
                drag = new(e.Pointer, e.GetPosition(this), card, task);
        }, RoutingStrategies.Tunnel, true);

        AddHandler(PointerMovedEvent, (_, e) =>
        {
            if (drag is not { } gesture || e.Pointer != gesture.Pointer) return;
            if (e.Pointer.Captured == null) { CancelDrag(); return; }
            var point = e.GetPosition(this);
            if (!Ghost.IsVisible)
            {
                if (((Vector)(point - gesture.Start)).Length < 6) return;
                gesture.Pointer.Capture(this);
                gesture.Card.Opacity = 0.4;
                DragTitle.Text = gesture.Task.Title;
                Ghost.IsVisible = true;
            }
            Canvas.SetLeft(Ghost, Math.Clamp(point.X - 50, 0, Bounds.Width - Ghost.Width));
            Canvas.SetTop(Ghost, Math.Max(0, Math.Min(point.Y + 12, Bounds.Height - Ghost.Bounds.Height)));
            var target = TargetAt(point);
            foreach (var lane in lanes) lane.Root.Classes.Set("target", target == lane && lane.Status != gesture.Task.Status);
            e.Handled = true;
        }, RoutingStrategies.Tunnel, true);

        AddHandler(PointerReleasedEvent, async (_, e) =>
        {
            if (drag is not { } gesture || gesture.Pointer != e.Pointer) return;
            if (!Ghost.IsVisible) { drag = null; return; }
            e.Handled = true;
            var target = TargetAt(e.GetPosition(this));
            CancelDrag();
            if (target != null) await Move(gesture.Task, target.Status);
        }, RoutingStrategies.Tunnel, true);

        PointerCaptureLost += (_, e) => { if (e.Source == this && drag != null) CancelDrag(); };
        Deactivated += (_, _) => CancelDrag();
    }

    Lane? TargetAt(Point point) => lanes.FirstOrDefault(l =>
        this.TranslatePoint(point, l.Root) is { } p && new Rect(l.Root.Bounds.Size).Contains(p));

    void CancelDrag()
    {
        if (drag is not { } gesture) return;
        drag = null;
        if (gesture.Pointer.Captured == this) gesture.Pointer.Capture(null);
        gesture.Card.Opacity = 1;
        Ghost.IsVisible = false;
        foreach (var lane in lanes) lane.Root.Classes.Remove("target");
    }
}
