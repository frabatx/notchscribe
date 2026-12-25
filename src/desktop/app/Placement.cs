using Avalonia;

namespace Notchscribe.Desktop;

// Mac work areas are expressed in points, Windows work areas in device pixels.
internal readonly record struct Anchor(PixelRect Area, double UnitsPerDip, int IconX)
{
    internal const int Width = 440;
    internal const int InitialHeight = 490;
    internal PixelRect Place(bool bottomRight, int contentHeight = InitialHeight)
    {
        var scale = UnitsPerDip;
        int Pixels(double dips) => (int)Math.Round(dips * scale);
        int gap = Math.Min(Pixels(10), Math.Min(Area.Width, Area.Height) / 4);
        int width = Math.Min(Pixels(Width), Area.Width - 2 * gap);
        int height = Math.Min(Pixels(contentHeight), Area.Height - 2 * gap);
        int end = Area.Right - width - gap;
        int left = bottomRight ? end : Math.Clamp(IconX - width / 2, Area.X + gap, end);
        int top = bottomRight ? Area.Bottom - height - gap : Area.Y + Math.Min(gap, Pixels(6));
        return new PixelRect(left, top, width, height);
    }
}
