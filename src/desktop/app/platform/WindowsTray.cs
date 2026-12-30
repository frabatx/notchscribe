using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Media.Imaging;

namespace Notchscribe.Desktop;

internal sealed class WindowsTray : IDisposable
{
    [StructLayout(LayoutKind.Sequential)]
    struct Point { public int X, Y; }
    [DllImport("user32.dll")] static extern bool GetCursorPos(out Point point);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(nint hwnd);

    readonly TrayIcon tray;
    readonly Dictionary<(Indicator, bool), WindowIcon> icons = [];
    readonly NativeMenuItem showItem = new("Show preview");
    readonly NativeMenuItem notifications = new("Notifications");
    internal readonly NativeMenuItem Microphone = new("Mute microphone") { IsVisible = false };
    readonly Window panel;
    long dismissedAt = -1000;
    Point lastPoint;

    internal WindowsTray(Window window, Action toggle, Action open, Action quit, Action mute, Action notices, Action settings, Action board)
    {
        panel = window;
        Win32Properties.SetWindowCornerPreference(window, Win32Properties.WindowCornerPreference.Round);
        var boardItem = new NativeMenuItem("Task board");
        boardItem.Click += (_, _) => board();
        var settingsItem = new NativeMenuItem("Settings…");
        settingsItem.Click += (_, _) => settings();
        var quitItem = new NativeMenuItem("Quit preview");
        showItem.Click += (_, _) => open();
        Microphone.Click += (_, _) => mute();
        notifications.Click += (_, _) => notices();
        quitItem.Click += (_, _) => quit();
        using var stream = typeof(WindowsTray).Assembly.GetManifestResourceStream("Studio.ico")!;
        var idle = new WindowIcon(stream);
        icons[(Indicator.Idle, false)] = idle;
        tray = new TrayIcon
        {
            Icon = idle,
            ToolTipText = "Notchscribe Desktop · Preview",
            Menu = new NativeMenu { Items = { showItem, Microphone, notifications, boardItem, settingsItem, new NativeMenuItemSeparator(), quitItem } },
            IsVisible = true
        };
        tray.Clicked += (_, _) =>
        {
            // A taskbar press may deactivate the window before the release reaches the icon.
            if (Environment.TickCount64 - dismissedAt < 400 && GetCursorPos(out var p)
                && Math.Abs(p.X - lastPoint.X) < 8 && Math.Abs(p.Y - lastPoint.Y) < 8)
            {
                dismissedAt = -1000;
                return;
            }
            toggle();
        };
        TrayIcon.SetIcons(Application.Current!, new TrayIcons { tray });
    }

    static WindowIcon Icon(Indicator state, bool badge)
    {
        var (glyph, color) = state switch
        {
            Indicator.Recording => ("mic", "#D71B3C"),
            Indicator.Muted => ("mute", "#A74C00"),
            Indicator.Draft => ("note", "#995215"),
            Indicator.Working => ("hourglass", "#2657BB"),
            _ => ("bell", "#2957AF")
        };
        using var image = new RenderTargetBitmap(new PixelSize(32, 32));
        using (var dc = image.CreateDrawingContext())
        {
            dc.DrawEllipse(Brush.Parse(color), new Pen(Brushes.White, 1.5), new Avalonia.Point(16, 16), 15, 15);
            using (dc.PushTransform(Matrix.CreateTranslation(4, 4)))
                dc.DrawGeometry(null, new Pen(Brushes.White, 2.5, lineCap: PenLineCap.Round,
                    lineJoin: PenLineJoin.Round), Glyph.Shape(glyph));
            if (badge) dc.DrawEllipse(Brushes.Crimson, new Pen(Brushes.White, 2), new Avalonia.Point(26, 6), 4, 4);
        }
        return new WindowIcon(image);
    }

    internal void Update(DesktopStatus status)
    {
        var key = (status.Icon, status.Unread > 0);
        if (!icons.TryGetValue(key, out var image)) icons[key] = image = Icon(key.Item1, key.Item2);
        tray.Icon = image;
        var label = status.Icon switch
        {
            Indicator.Recording => "Recording · " + status.Time,
            Indicator.Muted => "Mic off · " + status.Time,
            Indicator.Draft => "Draft ready for review",
            Indicator.Working => "Processing…",
            _ => "Preview"
        };
        tray.ToolTipText = "Notchscribe Desktop · " + label + (status.Unread > 0 ? $" · {status.Unread} unread" : "");
        showItem.Header = status.Live ? $"Open panel · {label}" : "Show preview";
        Microphone.Header = status.MicAction;
        Microphone.IsVisible = status.Live;
        notifications.Header = status.Unread > 0 ? $"Notifications ({status.Unread})" : "Notifications";
    }

    internal void RememberDeactivation()
    {
        if (GetCursorPos(out lastPoint)) dismissedAt = Environment.TickCount64;
    }

    internal Anchor ReadAnchor()
    {
        var screens = panel.Screens;
        var selected = GetCursorPos(out var p) ? screens.ScreenFromPoint(new PixelPoint(p.X, p.Y)) : null;
        var screen = selected ?? screens.Primary ?? screens.All[0];
        var area = screen.WorkingArea;
        return new(area, screen.Scaling, area.Right - (int)(95 * screen.Scaling));
    }

    internal void Activate()
    {
        if (panel.TryGetPlatformHandle() is not { Handle: not 0 } handle) return;
        SetForegroundWindow(handle.Handle);
    }

    public void Dispose()
    {
        TrayIcon.SetIcons(Application.Current!, null);
        tray.Dispose();
    }
}
