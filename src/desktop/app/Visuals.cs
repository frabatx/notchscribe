using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Media;

namespace Notchscribe.Desktop;

// Original, platform-independent 24-unit strokes. No icon fonts are needed.
public sealed class Glyph : TemplatedControl
{
    static readonly Dictionary<string, string> Paths = new()
    {
        ["board"] = "M3 4H21V20H3Z M9 4V20 M15 4V20",
        ["widget"] = "M3 4H21V20H3Z M3 10H21 M10 10V20",
        ["person"] = "M5 21V19A7 5 0 0 1 19 19V21 M12 11A4 4 0 1 1 12 3A4 4 0 1 1 12 11",
        ["terminal"] = "M3 5H21V19H3Z M7 9L10 12L7 15 M13 15H17",
        ["rays"] = "M12 2V22 M2 12H22 M7 3L17 21 M3 7L21 17 M3 17L21 7 M7 21L17 3",
        ["corner"] = "M5 4H19Q21 4 21 6V18Q21 20 19 20H5Q3 20 3 18V6Q3 4 5 4Z M10 15H16V9 M16 15L10 9",
        ["upper"] = "M5 4H19Q21 4 21 6V18Q21 20 19 20H5Q3 20 3 18V6Q3 4 5 4Z M8 12L12 8L16 12 M12 8V16",
        ["layers"] = "M2 8L12 2.5L22 8L12 13.5L2 8Z M2 12L12 17.5L22 12 M2 16L12 21.5L22 16",
        ["opaque"] = "M2 12L12 6.5L22 12L12 17.5L2 12Z",
        ["monitor"] = "M4 4H20Q22 4 22 6V16Q22 18 20 18H4Q2 18 2 16V6Q2 4 4 4Z M12 18V21 M8 21H16",
        ["bell"] = "M4 17H20L18 14V9A6 6 0 0 0 6 9V14L4 17Z M10 20Q12 23 14 20 M12 2V3",
        ["hourglass"] = "M5 3H19L18 8L12 12L18 16L19 21H5L6 16L12 12L6 8Z",
        ["pin"] = "M15 3L21 9 M16 4L9 10L6 10L4 12L12 20L14 18L14 15L20 8 M8 16L3 21",
        ["up"] = "M5 15L12 8L19 15",
        ["choice"] = "M7 9L12 4L17 9 M7 15L12 20L17 15",
        ["more"] = "M3 12H4 M11.5 12H12.5 M20 12H21",
        ["wave"] = "M2 10V14 M6 6V18 M10 2V22 M14 8V16 M18 4V20 M22 10V14",
        ["book"] = "M12 6Q7 3 2 5V19Q7 17 12 20Q17 17 22 19V5Q17 3 12 6V20",
        ["note"] = "M6 3H15L20 8V19Q20 21 18 21H6Q4 21 4 19V5Q4 3 6 3Z M14 3V9H20 M8 13H16 M8 17H14",
        ["today"] = "M5 5H19Q21 5 21 7V19Q21 21 19 21H5Q3 21 3 19V7Q3 5 5 5Z M3 10H21 M8 3V7 M16 3V7 M8 15L11 18L16 13",
        ["close"] = "M6 6L18 18 M6 18L18 6",
        ["moon"] = "M20.7 14.2A9 9 0 0 1 9.8 3.3A9 9 0 1 0 20.7 14.2Z",
        ["sun"] = "M17 12A5 5 0 1 1 7 12A5 5 0 1 1 17 12 M12 2V4 M12 20V22 M2 12H4 M20 12H22 M5 5L6.5 6.5 M17.5 17.5L19 19 M5 19L6.5 17.5 M17.5 6.5L19 5",
        ["mic"] = "M9 5A3 3 0 0 1 15 5V11A3 3 0 0 1 9 11Z M5 10V11A7 7 0 0 0 19 11V10 M12 18V22 M9 22H15",
        ["mute"] = "M10 3A3 3 0 0 1 15 5V10 M9 9V11Q9 14 12 14 M5 10V11A7 7 0 0 0 16.9 16.1 M19 12V10 M12 18V22 M9 22H15 M3 3L21 21",
        ["mark"] = "M7 3H17Q19 3 19 5V21L12 16L5 21V5Q5 3 7 3Z",
        ["folder"] = "M4 5H9L12 8H20Q22 8 22 10V18Q22 20 20 20H4Q2 20 2 18V7Q2 5 4 5Z M3 11H21",
        ["right"] = "M9 5L16 12L9 19",
        ["down"] = "M5 9L12 16L19 9",
        ["back"] = "M15 5L8 12L15 19",
        ["plus"] = "M12 4V20 M4 12H20",
        ["check"] = "M4 12L9 17L20 6",
        ["save"] = "M4 13V19Q4 21 6 21H18Q20 21 20 19V13 M12 3V15 M7 10L12 15L17 10",
        ["speaker"] = "M3 9H7L12 5V19L7 15H3Z M16 9Q19 12 16 15 M19 6Q24 12 19 18",
        ["refresh"] = "M5 7A9 9 0 1 1 3.5 15 M4 3V9H10",
        ["edit"] = "M4 16L16 4Q18 2 20 4Q22 6 20 8L8 20L3 21Z M14 6L18 10",
        ["project"] = "M3 7L12 2L21 7V17L12 22L3 17Z M3 7L12 12L21 7 M12 12V22",
    };
    public static readonly StyledProperty<string> KindProperty =
        AvaloniaProperty.Register<Glyph, string>(nameof(Kind), "wave");
    public string Kind { get => GetValue(KindProperty); set => SetValue(KindProperty, value); }
    internal static StreamGeometry Shape(string name) => StreamGeometry.Parse(Paths[name]);
    static Glyph() => AffectsRender<Glyph>(KindProperty, ForegroundProperty);
    public Glyph() { Width = 16; Height = 16; VerticalAlignment = Avalonia.Layout.VerticalAlignment.Center; }
    public override void Render(DrawingContext dc)
    {
        using var scale = dc.PushTransform(Matrix.CreateScale(Bounds.Width / 24, Bounds.Height / 24));
        var stroke = new Pen(Foreground, Kind == "wave" ? 2.5 : 2, lineCap: PenLineCap.Round, lineJoin: PenLineJoin.Round);
        dc.DrawGeometry(null, stroke, Shape(Kind));
    }
}
