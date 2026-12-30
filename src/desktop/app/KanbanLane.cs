using Avalonia;
using Avalonia.Animation;
using Avalonia.Animation.Easings;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.VisualTree;
using static Notchscribe.Desktop.BoardView;
using static Notchscribe.Desktop.TaskCards;

namespace Notchscribe.Desktop;

public partial class KanbanWindow
{
    sealed class Lane
    {
        readonly KanbanWindow window;
        internal readonly string Status;
        internal readonly Border Root = new() { BorderThickness = new(0.5),
            CornerRadius = new(9), Padding = new(3) };
        readonly StackPanel cards = new() { Spacing = 8, Margin = new(0, 0, 0, 6) };
        Item[] items = [];
        readonly ScrollViewer scroll = new() { HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled };
        readonly TextBlock count = Text("");
        readonly Button add = new() { Content = Icon("plus", "Second") };
        int limit = Batch;

        internal Lane(string status, string color, KanbanWindow window)
        {
            Status = status;
            this.window = window;
            var dot = new Border { Width = 10, Height = 10, CornerRadius = new(5), BorderThickness = new(1.5) };
            dot.Bind(Border.BorderBrushProperty, dot.GetResourceObservable(color));
            if (status != "To Do") dot.Bind(Border.BackgroundProperty, dot.GetResourceObservable(color));
            add.Classes.Add("flat");
            AutomationProperties.SetName(add, "Add task to " + status);
            add.Click += (_, _) => window.Edit(null, status);
            var header = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7,
                Children = { dot, Text(status, 12.5, "Ink", true), count } };
            var bar = new Grid { ColumnDefinitions = new("*,Auto"), Margin = new(3, 0, 11, 8), Children = { header, add } };
            Grid.SetColumn(add, 1);
            scroll.Classes.Add("lane");
            slot.Bind(Border.BackgroundProperty, slot.GetResourceObservable("SelectionFill"));
            slot.Bind(Border.BorderBrushProperty, slot.GetResourceObservable("Accent"));
            scroll.Content = new Grid { Margin = new(0, 0, 11, 0), Children = { slot, cards } };
            Grid.SetRow(scroll, 1);
            Root.Child = new Grid { RowDefinitions = new("Auto,*"), Children = { bar, scroll } };
        }

        internal void Reset() { limit = Batch; scroll.Offset = default; }

        internal void Draw(Data data, Item[] tasks, DateTime today)
        {
            items = tasks;
            count.Text = tasks.Length.ToString();
            add.IsEnabled = data.Error == null;
            cards.Children.Clear();
            if (tasks.Length == 0)
            {
                var empty = Text("No tasks");
                empty.HorizontalAlignment = HorizontalAlignment.Center;
                var placeholder = new Border { Child = empty, Padding = new(0, 24), BorderThickness = new(1), CornerRadius = new(7) };
                placeholder.Bind(Border.BorderBrushProperty, placeholder.GetResourceObservable("Line"));
                cards.Children.Add(placeholder);
            }
            foreach (var task in tasks.Take(limit))
            {
                var card = Ticket(data, task, today);
                card.Click += (_, _) => window.Edit(task);
                cards.Children.Add(card);
            }
            if (tasks.Length > limit)
            {
                var more = new Button { Content = $"Show more · {tasks.Length - limit} left", HorizontalAlignment = HorizontalAlignment.Stretch };
                more.Classes.Add("flat");
                more.Click += (_, _) => { limit += Batch; Draw(data, tasks, today); };
                cards.Children.Add(more);
            }
        }

        readonly Border slot = new() { IsVisible = false, IsHitTestVisible = false,
            BorderThickness = new(1), CornerRadius = new(8), VerticalAlignment = VerticalAlignment.Top };

        internal int IndexOf(Item task) => Array.IndexOf(items, task);
        internal Point? Landing => cards.TranslatePoint(new Point(0, slot.Margin.Top), window);

        internal void Include(int index)
        {
            if (index >= limit) limit += Batch;
        }

        internal (string? Before, string? After) Neighbors(Item task, int? index)
        {
            if (index is not int position) return default;
            var rest = items.Where(t => t.Id != task.Id).ToArray();
            return (rest.ElementAtOrDefault(position)?.Id, rest.ElementAtOrDefault(position - 1)?.Id);
        }

        // Use the resting geometry, never the animated bounds. Crossing a card's
        // midpoint must not cause it to keep switching sides under the pointer.
        internal int SlotAt(double top, Button moving)
        {
            double y = top - (scroll.TranslatePoint(default, window)?.Y ?? 0) + scroll.Offset.Y;
            int index = 0;
            foreach (var child in cards.Children)
            {
                if (child == moving || child.Tag is not Item) continue;
                if (y < child.Bounds.Height / 2) break;
                y -= child.Bounds.Height + cards.Spacing;
                index++;
            }
            return index;
        }

        internal double EdgeSpeed(Point point)
        {
            if (window.TranslatePoint(point, scroll) is not { } p || p.Y < 0 || p.Y > scroll.Bounds.Height) return 0;
            const double edge = 36;
            return 10 * (Math.Max(0, p.Y - scroll.Bounds.Height + edge) - Math.Max(0, edge - p.Y)) / edge;
        }

        internal bool ScrollAtEdge(Point point)
        {
            var previous = scroll.Offset;
            scroll.Offset = new(0, previous.Y + EdgeSpeed(point));
            return previous != scroll.Offset;
        }

        internal void Preview(Button? moving, int index)
        {
            bool target = index >= 0;
            Root.Classes.Set("target", target);
            slot.IsVisible = target;
            bool source = moving?.Parent == cards;
            double gap = (moving?.Bounds.Height ?? 0) + cards.Spacing;
            // Keep space for the last translated ticket in the scroll extent.
            cards.Margin = new(0, 0, 0, 6 + (target && !source ? gap : 0));
            double top = 0;
            int row = 0;
            foreach (var child in cards.Children)
            {
                if (items.Length == 0) { child.Opacity = target ? 0 : 1; break; }
                if (child == moving) continue;
                Shift(child, moving == null ? 0 : top + (target && row >= index ? gap : 0) - child.Bounds.Y);
                if (child.Tag is Item)
                {
                    top += child.Bounds.Height + cards.Spacing;
                    row++;
                    if (row == index) slot.Margin = new(0, top, 0, 0);
                }
            }
            if (!target) return;
            if (index == 0) slot.Margin = default;
            slot.Height = moving!.Bounds.Height;
        }

        void Shift(Control child, double offset)
        {
            if (child.RenderTransform is not TranslateTransform translate)
            {
                if (offset == 0) return;
                // The Fluent button transform competes with the translation on rapid reversals.
                child.Transitions = null;
                child.RenderTransform = translate = new TranslateTransform();
                if (window.animate)
                    translate.Transitions = [new DoubleTransition { Property = TranslateTransform.YProperty,
                        Duration = TimeSpan.FromMilliseconds(165), Easing = new CubicEaseOut() }];
            }
            translate.Y = offset;
        }
    }
}
