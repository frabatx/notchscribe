using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Controls;

namespace Notchscribe.Desktop;

internal sealed class Mac : IDisposable
{
    const string Library = "StudioMenu";
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate void Handler(int action);
    [DllImport(Library)] static extern void studio_start(Handler callback);
    [DllImport(Library)] internal static extern int studio_sidebar(nint window, int dark);
    [DllImport(Library)] internal static extern int studio_reduce_motion();
    [DllImport(Library)] static extern int studio_attach(nint window);
    [DllImport(Library)] static extern void studio_appearance(int dark);
    [DllImport(Library)] static extern void studio_status(int icon,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string time, int unread);
    [DllImport(Library)] internal static extern int studio_test_status(int micClick);
    [DllImport(Library)] static extern void studio_metrics([Out] int[] area);
    [DllImport(Library)] static extern void studio_watch(int visible);
    [DllImport(Library)] static extern void studio_stop();
    [DllImport(Library)] internal static extern void studio_test_click();
    [DllImport(Library)] internal static extern void studio_test_input(int x, int y);
    [DllImport(Library)] internal static extern void studio_test_frame([Out] int[] frame);

    readonly Handler callback; // Root the native callback until the status item is removed.
    internal int Material { get; }
    internal Mac(Window window, Handler callback)
    {
        this.callback = callback;
        studio_start(callback);
        if (window.TryGetPlatformHandle() is { Handle: not 0 } handle)
            Material = studio_attach(handle.Handle);
    }

    internal bool Ready { get; private set; }
    internal Anchor ReadAnchor()
    {
        var r = new int[6];
        studio_metrics(r);
        Ready = r[5] != 0;
        return new(new PixelRect(r[0], r[1], r[2], r[3]), 1, r[4]);
    }

    internal void SetAppearance(bool dark) => studio_appearance(dark ? 1 : 0);
    internal void Update(DesktopStatus status) => studio_status((int)status.Icon, status.Time, status.Unread);
    internal void SetVisible(bool visible) => studio_watch(visible ? 1 : 0);
    public void Dispose() => studio_stop();
}
