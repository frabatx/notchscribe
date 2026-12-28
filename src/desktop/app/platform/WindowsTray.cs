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
    readonly WindowIcon idle, recording;
    readonly Window panel;
    long dismissedAt = -1000;
    Point lastPoint;

    internal WindowsTray(Window window, Action toggle, Action open, Action quit)
    {
        panel = window;
        Win32Properties.SetWindowCornerPreference(window, Win32Properties.WindowCornerPreference.Round);
        var showItem = new NativeMenuItem("Show preview");
        var quitItem = new NativeMenuItem("Quit preview");
        showItem.Click += (_, _) => open();
        quitItem.Click += (_, _) => quit();
        using var stream = typeof(WindowsTray).Assembly.GetManifestResourceStream("Studio.ico")!;
        idle = new WindowIcon(stream);
        using var indicator = new RenderTargetBitmap(new PixelSize(32, 32));
        using (var dc = indicator.CreateDrawingContext())
        {
            dc.DrawEllipse(new SolidColorBrush(Color.Parse("#EE253F")), new Pen(Brushes.White, 2),
                new Avalonia.Point(16, 16), 14, 14);
            dc.DrawRectangle(Brushes.White, null, new Rect(10, 10, 12, 12), 2, 2);
        }
        recording = new WindowIcon(indicator);
        tray = new TrayIcon
        {
            Icon = idle,
            ToolTipText = "Notchscribe Desktop · Preview",
            Menu = new NativeMenu { Items = { showItem, quitItem } },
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

    internal void Recording(bool active)
    {
        tray.Icon = active ? recording : idle;
        tray.ToolTipText = active ? "Notchscribe Desktop · Recording" : "Notchscribe Desktop · Preview";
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
