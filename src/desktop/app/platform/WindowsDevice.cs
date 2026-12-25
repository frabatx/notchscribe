using System.Runtime.InteropServices;
using System.Text.Json;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Threading;
using NAudio.Wave;
using SkiaSharp;

namespace Notchscribe.Desktop;

// Keep the Windows-specific APIs out of the panel and its interaction logic.
internal sealed class WindowsDevice : PreviewDevice
{
    readonly Window host;
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(350) };
    readonly Dictionary<string, PixelRect> displays = new();
    int current;
    PixelRect target;
    WaveInEvent? mic;

    internal WindowsDevice(Window host)
    {
        this.host = host;
        timer.Tick += (_, _) => Snapshot();
    }

    internal override void Send(Request command, int token = 0, string value = "")
    {
        if (command == Request.Refresh)
        {
            displays.Clear();
            var items = new List<Device>();
            foreach (var screen in host.Screens.All.OrderByDescending(s => s.IsPrimary))
            {
                var bounds = screen.Bounds;
                string key = $"screen:{bounds.X},{bounds.Y}";
                displays[key] = bounds;
                string name = screen.IsPrimary ? "Main screen" : $"Display {displays.Count + 1}";
                items.Add(new(key, $"{name} ({bounds.Width}×{bounds.Height})"));
            }
            items.Add(new("mic:", "Windows default"));
            try
            {
                for (int i = 0; i < WaveInEvent.DeviceCount; i++) items.Add(new($"mic:{i}", WaveInEvent.GetCapabilities(i).ProductName));
            }
            catch (Exception) { /* Default input is still offered. */ }
            Deliver(Update.Devices, 0, JsonSerializer.SerializeToUtf8Bytes(items));
        }
        if (command is Request.Start or Request.Stop or Request.Dispose)
        {
            timer.Stop();
            if (command != Request.Start && host.TryGetPlatformHandle() is { Handle: not 0 } win)
                SetWindowDisplayAffinity(win.Handle, 0);
        }
        if (command is Request.Test or Request.StopTest or Request.Dispose)
        {
            var old = mic; mic = null;
            old?.Dispose();
        }
        if (command == Request.Start)
        {
            if (!displays.TryGetValue(value, out target)) { Deliver(Update.Failed, token); return; }
            current = token;
            if (host.TryGetPlatformHandle() is { Handle: not 0 } h)
                SetWindowDisplayAffinity(h.Handle, 0x11);
            timer.Start();
            Snapshot();
        }
        if (command == Request.Test)
        {
            try
            {
                var input = new WaveInEvent
                {
                    DeviceNumber = int.TryParse(value, out int n) ? n : -1,
                    WaveFormat = new WaveFormat(16000, 16, 1),
                    BufferMilliseconds = 100
                };
                mic = input;
                input.DataAvailable += (_, e) =>
                {
                    int peak = 0;
                    for (int i = 0; i + 1 < e.BytesRecorded; i += 2)
                        peak = Math.Max(peak, Math.Abs((int)BitConverter.ToInt16(e.Buffer, i)));
                    Deliver(Update.Level, token, [(byte)Math.Min(100, Math.Sqrt(peak / 32768.0) * 140)]);
                };
                input.StartRecording();
                Deliver(Update.PermissionFinished, token);
            }
            catch (Exception) { Deliver(Update.MicrophoneFailed, token); }
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    struct BitmapInfo
    {
        public uint Size; public int Width, Height;
        public ushort Planes, Bits; public uint Compression, ImageSize;
        public int X, Y; public uint Colors, Important, Mask;
    }
    [DllImport("user32.dll")] static extern bool SetWindowDisplayAffinity(nint h, uint affinity);
    [DllImport("user32.dll")] static extern nint GetDC(nint h);
    [DllImport("user32.dll")] static extern int ReleaseDC(nint h, nint dc);
    [DllImport("gdi32.dll")] static extern nint CreateCompatibleDC(nint dc);
    [DllImport("gdi32.dll")] static extern nint CreateDIBSection(nint dc, ref BitmapInfo info, uint usage, out nint pixels, nint section, uint offset);
    [DllImport("gdi32.dll")] static extern nint SelectObject(nint dc, nint value);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(nint h);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(nint dc);
    [DllImport("gdi32.dll")] static extern bool GdiFlush();
    [DllImport("gdi32.dll")] static extern int SetStretchBltMode(nint dc, int mode);
    [DllImport("gdi32.dll")] static extern bool StretchBlt(nint to, int x, int y, int w, int h, nint from, int sx, int sy, int sw, int sh, uint rop);

    void Snapshot()
    {
        if (!timer.IsEnabled) return;
        nint screen = 0, dc = 0, dib = 0, old = 0;
        try
        {
            if (!host.Screens.All.Any(s => s.Bounds == target)) throw new InvalidOperationException();
            double scale = Math.Min(960d / target.Width, 720d / target.Height);
            int w = (int)(target.Width * scale), h = (int)(target.Height * scale);
            screen = GetDC(0);
            dc = CreateCompatibleDC(screen);
            var info = new BitmapInfo { Size = 40, Width = w, Height = -h, Planes = 1, Bits = 32 };
            dib = CreateDIBSection(dc, ref info, 0, out var ptr, 0, 0);
            if (screen == 0 || dc == 0 || dib == 0 || ptr == 0) throw new InvalidOperationException();
            old = SelectObject(dc, dib);
            SetStretchBltMode(dc, 4);
            if (!StretchBlt(dc, 0, 0, w, h, screen, target.X, target.Y, target.Width, target.Height, 0x00CC0020))
                throw new InvalidOperationException();
            GdiFlush();
            using var frame = new SKBitmap();
            if (!frame.InstallPixels(new SKImageInfo(w, h, SKColorType.Bgra8888, SKAlphaType.Opaque), ptr, w * 4))
                throw new InvalidOperationException();
            using var jpeg = frame.Encode(SKEncodedImageFormat.Jpeg, 85);
            Deliver(Update.Frame, current, jpeg.ToArray());
        }
        catch (Exception) { timer.Stop(); Deliver(Update.Failed, current); }
        finally
        {
            if (old != 0) SelectObject(dc, old);
            if (dib != 0) DeleteObject(dib);
            if (dc != 0) DeleteDC(dc);
            if (screen != 0) ReleaseDC(0, screen);
        }
    }
}
