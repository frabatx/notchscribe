using Avalonia;
using Avalonia.Animation;
using Avalonia.Animation.Easings;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Threading;
using Avalonia.VisualTree;
using static Notchscribe.Desktop.BoardView;

namespace Notchscribe.Desktop;

public partial class KanbanWindow
{
    // Keep gestures and the floating card inside this window. No clipboard payload.
    sealed record Gesture(IPointer Pointer, Point Start, Button Card, Item Task);
    Gesture? drag;
    readonly DispatcherTimer edgeScroll = new() { Interval = TimeSpan.FromMilliseconds(16) };
    Point lastPoint, grab;
    Lane? destination;
    int insertion;

    readonly bool animate = MotionAllowed();

    static bool MotionAllowed()
    {
#if WINDOWS
        return new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;
#else
        return !OperatingSystem.IsMacOS() || Mac.studio_reduce_motion() == 0;
#endif
    }

    void AttachDrag()
    {
        edgeScroll.Tick += (_, _) =>
        {
            if (destination?.ScrollAtEdge(lastPoint) == true) PreviewDrop(lastPoint);
            else edgeScroll.Stop();
        };
        AddHandler(PointerPressedEvent, (_, e) =>
        {
            if (drag != null || saving || Editing || !e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) return;
            if (e.Source is Visual v && v.GetSelfAndVisualAncestors().OfType<Button>().FirstOrDefault()
                is { Tag: Item task } card && card.Classes.Contains("ticket"))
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
                Lift(gesture.Card, gesture.Start);
            }
            PreviewDrop(point);
            e.Handled = true;
        }, RoutingStrategies.Tunnel, true);

        AddHandler(PointerReleasedEvent, async (_, e) =>
        {
            if (drag is not { } gesture || gesture.Pointer != e.Pointer) return;
            if (!Ghost.IsVisible) { drag = null; return; }
            e.Handled = true;
            PreviewDrop(e.GetPosition(this));
            ReleasePointer();
            try
            {
                if (destination != null) await Move(gesture.Task, destination.Status, insertion);
            }
            finally { ClearPreview(); }
        }, RoutingStrategies.Tunnel, true);

        PointerCaptureLost += (_, e) =>
        {
            if (drag is { } gesture && (e.Source == this || (!Ghost.IsVisible &&
                e.Source == gesture.Card && gesture.Pointer.Captured != this))) CancelDrag();
        };
        Deactivated += (_, _) => CancelDrag();
        Closed += (_, _) => CancelDrag();
    }

    Button? lifted;

    Task Settle(Lane target)
    {
        if (!animate || lifted == null || target.Landing is not { } end) return Task.CompletedTask;
        // The slide runs concurrently with the save. Keep the space open until
        // both are finished so even a fast local reorder has a soft landing.
        var duration = TimeSpan.FromMilliseconds(145);
        Ghost.Transitions = [
            new DoubleTransition { Property = Canvas.LeftProperty, Duration = duration, Easing = new CubicEaseOut() },
            new DoubleTransition { Property = Canvas.TopProperty, Duration = duration, Easing = new CubicEaseOut() }
        ];
        Canvas.SetLeft(Ghost, end.X);
        Canvas.SetTop(Ghost, end.Y);
        return Task.Delay(duration);
    }

    internal void Lift(Button card, Point start)
    {
        lifted = card;
        grab = this.TranslatePoint(start, card) ?? default;
        card.Opacity = 0;
        ToolTip.SetIsOpen(card, false);
        Ghost.Width = card.Bounds.Width;
        Ghost.Height = card.Bounds.Height;
        Ghost.Child = TaskCards.Face(session.Current!, (Item)card.Tag!, DateTime.Today);
        Ghost.IsVisible = true;
    }

    internal void PreviewDrop(Point point)
    {
        if (lifted == null) return;
        lastPoint = point;
        Canvas.SetLeft(Ghost, Math.Clamp(point.X - grab.X, 0, Math.Max(0, Bounds.Width - Ghost.Width)));
        Canvas.SetTop(Ghost, Math.Clamp(point.Y - grab.Y, 0, Math.Max(0, Bounds.Height - Ghost.Height)));
        var target = lanes.FirstOrDefault(l =>
            this.TranslatePoint(point, l.Root) is { } p && new Rect(l.Root.Bounds.Size).Contains(p));
        int index = target?.SlotAt(point.Y - grab.Y, lifted) ?? -1;
        if (target != null && target.EdgeSpeed(point) != 0) edgeScroll.Start();
        else edgeScroll.Stop();
        if (target == destination && index == insertion) return;
        destination = target;
        insertion = index;
        foreach (var lane in lanes) lane.Preview(lifted, lane == target ? index : -1);
    }

    void ReleasePointer()
    {
        edgeScroll.Stop();
        var gesture = drag;
        drag = null;
        if (gesture?.Pointer.Captured == this) gesture.Pointer.Capture(null);
    }

    void CancelDrag()
    {
        if (drag == null) return;
        ReleasePointer();
        ClearPreview();
    }

    internal void ClearPreview()
    {
        edgeScroll.Stop();
        destination = null;
        insertion = -1;
        if (lifted == null) return;
        lifted.Opacity = 1;
        lifted = null;
        Ghost.IsVisible = false;
        Ghost.Transitions = null;
        Ghost.Child = null;
        foreach (var lane in lanes) lane.Preview(null, -1);
    }
}
