using System.Runtime.InteropServices;
using System.Text.Json;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Threading;
using Microsoft.VisualBasic.FileIO;
using NAudio.CoreAudioApi;
using NAudio.Wave;
using SkiaSharp;

namespace Notchscribe.Desktop;

// Keep the Windows-specific APIs out of the panel and its interaction logic.
internal interface IWindowsCapture
{
    IWaveIn OpenMicrophone(string id);
    Task<IWaveIn> OpenOutput(string source);
    void Recording(bool active);
    Task<byte[]> Capture(string id);
    void Retain(string id);
    void Recycle(string folder);
}

internal sealed class WindowsDevice : PreviewDevice, IWindowsCapture
{
    readonly Window host;
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(350) };
    readonly Dictionary<string, (PixelRect Bounds, nint Monitor)> displays = new();
    bool recording;
    int current;
    string source = "";
    WasapiCapture? mic;
    bool pending;
#if WINDOWS
    readonly Dictionary<string, WindowsWindowCapture> streams = [];
#endif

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
                var monitor = screen.TryGetPlatformHandle()?.Handle ?? 0;
                // Another monitor can inherit the same coordinates when a display is unplugged.
                string key = monitor != 0 ? $"screen:monitor:{monitor}" : $"screen:{bounds.X},{bounds.Y}";
                displays[key] = (bounds, monitor);
                string name = screen.IsPrimary ? "Main screen" : $"Display {displays.Count}";
                items.Add(new(key, $"{name} ({bounds.Width}×{bounds.Height})"));
            }
            items.AddRange(WindowsTarget.List());
            items.Add(new("mic:", "Windows default"));
            try
            {
                using var endpoints = new MMDeviceEnumerator();
                foreach (var endpoint in endpoints.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active))
                {
                    using (endpoint) items.Add(new("mic:" + endpoint.ID, endpoint.FriendlyName));
                }
            }
            catch (Exception) { /* Default input is still offered. */ }
            Deliver(Update.Devices, 0, JsonSerializer.SerializeToUtf8Bytes(items));
        }
        if (command is Request.Start or Request.Stop or Request.Dispose)
        {
            timer.Stop();
            if (!recording || command == Request.Dispose) Retain("");
            if (!recording && command != Request.Start && host.TryGetPlatformHandle() is { Handle: not 0 } win)
                SetWindowDisplayAffinity(win.Handle, 0);
        }
        if (command is Request.Test or Request.StopTest or Request.Dispose)
        {
            var old = mic; mic = null;
            old?.Dispose();
        }
        if (command == Request.Start)
        {
            source = value;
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
                var input = Microphone(value);
                mic = input;
                input.DataAvailable += (_, e) =>
                {
                    int peak = 0;
                    for (int i = 0; i + 1 < e.BytesRecorded; i += 2)
                        peak = Math.Max(peak, Math.Abs((int)BitConverter.ToInt16(e.Buffer, i)));
                    Deliver(Update.Level, token, [(byte)Math.Min(100, Math.Sqrt(peak / 32768.0) * 140)]);
                };
                input.RecordingStopped += (_, _) =>
                {
                    if (mic == input) Deliver(Update.MicrophoneFailed, token);
                };
                input.StartRecording();
                Deliver(Update.PermissionFinished, token);
            }
            catch (Exception) { Deliver(Update.MicrophoneFailed, token); }
        }
    }

    public IWaveIn OpenMicrophone(string id) => Microphone(id);
    public Task<IWaveIn> OpenOutput(string source)
    {
        if (WindowsTarget.Parse(source) is { } target)
        {
#if WINDOWS
            return WindowsProcessAudio.Open(target);
#else
            throw new PlatformNotSupportedException();
#endif
        }
        return Task.FromResult<IWaveIn>(new WasapiLoopbackCapture { WaveFormat = new WaveFormat(WindowsTrack.Rate, 16, 1) });
    }
    public void Recycle(string folder) =>
        FileSystem.DeleteDirectory(folder, UIOption.OnlyErrorDialogs, RecycleOption.SendToRecycleBin, UICancelOption.ThrowException);

    static WasapiCapture Microphone(string id)
    {
        using var endpoints = new MMDeviceEnumerator();
        using var endpoint = id.Length == 0 ? endpoints.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Multimedia)
            : endpoints.GetDevice(id);
        if (endpoint.State != DeviceState.Active || endpoint.DataFlow != DataFlow.Capture)
            throw new InvalidOperationException();
        return new WasapiCapture(endpoint) { WaveFormat = new WaveFormat(WindowsTrack.Rate, 16, 1) };
    }

    public void Recording(bool active)
    {
        recording = active;
        if (!active) Retain("");
        if (host.TryGetPlatformHandle() is { Handle: not 0 } h)
            SetWindowDisplayAffinity(h.Handle, active ? 0x11u : 0u);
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

    async void Snapshot()
    {
        if (!timer.IsEnabled || pending) return;
        int token = current;
        pending = true;
        try { Deliver(Update.Frame, token, await Capture(source)); }
        catch (Exception)
        {
            if (token == current && timer.IsEnabled) { timer.Stop(); Deliver(Update.Failed, token); }
        }
        finally { pending = false; }
    }

    public void Retain(string id)
    {
#if WINDOWS
        foreach (var key in streams.Keys.Where(key => key != id).ToArray())
            if (streams.Remove(key, out var stream)) stream.Dispose();
#endif
    }

    public Task<byte[]> Capture(string id)
    {
        if (WindowsTarget.Parse(id) is { } target)
        {
#if WINDOWS
            return WindowFrame(id, target);
#else
            throw new PlatformNotSupportedException();
#endif
        }
        return Task.FromResult(DisplayFrame(id));
    }

#if WINDOWS
    async Task<byte[]> WindowFrame(string id, WindowsTarget target)
    {
        var handle = target.Resolve();
        if (!streams.TryGetValue(id, out var stream) || stream.Handle != handle)
        {
            stream?.Dispose();
            streams.Remove(id);
            streams[id] = stream = new WindowsWindowCapture(handle);
        }
        var bytes = await stream.Read();
        // Check the owner again after the asynchronous first frame.
        (target with { Window = handle }).Resolve();
        return bytes;
    }
#endif

    byte[] DisplayFrame(string id)
    {
        if (!displays.TryGetValue(id, out var selected) || !host.Screens.All.Any(
            s => s.Bounds == selected.Bounds && (s.TryGetPlatformHandle()?.Handle ?? 0) == selected.Monitor))
            throw new InvalidOperationException();
        var target = selected.Bounds;
        nint screen = 0, dc = 0, dib = 0, old = 0;
        try
        {
            double scale = Math.Min(1, Math.Min(1600d / target.Width, 1000d / target.Height));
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
            return jpeg.ToArray();
        }
        finally
        {
            if (old != 0) SelectObject(dc, old);
            if (dib != 0) DeleteObject(dib);
            if (dc != 0) DeleteDC(dc);
            if (screen != 0) ReleaseDC(0, screen);
        }
    }
}
