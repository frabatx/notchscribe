#if WINDOWS
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using SkiaSharp;
using Windows.Graphics.Capture;
using Windows.Graphics.DirectX;
using Windows.Graphics.DirectX.Direct3D11;
using Windows.Graphics.Imaging;
using WinRT;

namespace Notchscribe.Desktop;

// Use a single WGC session for the selected HWND. Cropping a display would
// also save unrelated windows and notifications that cover the meeting.
internal sealed class WindowsWindowCapture : IDisposable
{
    [ComImport, Guid("3628E81B-3CAC-4C60-B7F4-23CE0E0C3356"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IGraphicsCaptureItemInterop
    {
        nint CreateForWindow(nint hwnd, in Guid iid);
    }

    [DllImport("d3d11.dll", PreserveSig = false)]
    static extern void D3D11CreateDevice(nint adapter, int driver, nint software, uint flags,
        nint levels, uint count, uint sdk, out nint device, out int level, nint context);
    [DllImport("d3d11.dll", PreserveSig = false)]
    static extern void CreateDirect3D11DeviceFromDXGIDevice(nint dxgi, out nint result);

    static IDirect3DDevice CreateDevice()
    {
        nint device = 0, dxgi = 0, result = 0;
        try
        {
            try { D3D11CreateDevice(0, 1, 0, 0x20, 0, 0, 7, out device, out _, 0); }
            catch (COMException)
            {
                // Software D3D on systems without a hardware driver.
                D3D11CreateDevice(0, 5, 0, 0x20, 0, 0, 7, out device, out _, 0);
            }
            var iid = new Guid("54EC77FA-1377-44E6-8C32-88FD5F44C84C");
            Marshal.ThrowExceptionForHR(Marshal.QueryInterface(device, in iid, out dxgi));
            CreateDirect3D11DeviceFromDXGIDevice(dxgi, out result);
            return MarshalInterface<IDirect3DDevice>.FromAbi(result);
        }
        finally
        {
            if (result != 0) Marshal.Release(result);
            if (dxgi != 0) Marshal.Release(dxgi);
            if (device != 0) Marshal.Release(device);
        }
    }

    readonly IDirect3DDevice device;
    readonly GraphicsCaptureItem item;
    readonly Direct3D11CaptureFramePool pool;
    readonly GraphicsCaptureSession session;
    readonly TaskCompletionSource first = new(TaskCreationOptions.RunContinuationsAsynchronously);
    const DirectXPixelFormat Format = DirectXPixelFormat.B8G8R8A8UIntNormalized;
    internal nint Handle { get; }
    volatile bool closed;
    byte[]? last;

    internal WindowsWindowCapture(nint handle)
    {
        if (!GraphicsCaptureSession.IsSupported()) throw new PlatformNotSupportedException();
        Handle = handle;
        var factory = GraphicsCaptureItem.As<IGraphicsCaptureItemInterop>();
        var ptr = factory.CreateForWindow(handle, new Guid("79C3F95B-31F7-4EC2-A464-632EF5D30760"));
        try { item = GraphicsCaptureItem.FromAbi(ptr); }
        finally { Marshal.Release(ptr); }
        device = CreateDevice();
        try
        {
            pool = Direct3D11CaptureFramePool.CreateFreeThreaded(device, Format, 2, item.Size);
            session = pool.CreateCaptureSession(item);
            pool.FrameArrived += Arrived;
            item.Closed += Closed;
            session.StartCapture();
        }
        catch { Dispose(); throw; }
    }

    void Arrived(Direct3D11CaptureFramePool sender, object args) => first.TrySetResult();
    void Closed(GraphicsCaptureItem sender, object args) { closed = true; first.TrySetCanceled(); }

    internal async Task<byte[]> Read()
    {
        await first.Task.WaitAsync(TimeSpan.FromSeconds(4));
        if (closed) throw new InvalidOperationException();
        using var frame = pool.TryGetNextFrame();
        if (frame == null) return last ?? throw new InvalidOperationException();
        var size = frame.ContentSize;
        if (size.Width <= 0 || size.Height <= 0) throw new InvalidOperationException();
        using var bitmap = await SoftwareBitmap.CreateCopyFromSurfaceAsync(frame.Surface);
        if (closed) throw new InvalidOperationException();
        if (size.Width != bitmap.PixelWidth || size.Height != bitmap.PixelHeight)
        {
            frame.Dispose();
            pool.Recreate(device, Format, 2, size);
            // Never encode padded or undefined pixels left behind by a resize.
            if (last != null) return last;
            throw new InvalidOperationException();
        }
        using var pixels = new SKBitmap(bitmap.PixelWidth, bitmap.PixelHeight, SKColorType.Bgra8888, SKAlphaType.Opaque);
        var bytes = new byte[pixels.ByteCount];
        bitmap.CopyToBuffer(bytes.AsBuffer());
        Marshal.Copy(bytes, 0, pixels.GetPixels(), bytes.Length);
        double scale = Math.Min(1, Math.Min(1600d / pixels.Width, 1000d / pixels.Height));
        using var reduced = scale < 1 ? pixels.Resize(new SKImageInfo(Math.Max(1, (int)(pixels.Width * scale)),
            Math.Max(1, (int)(pixels.Height * scale))), new SKSamplingOptions(SKFilterMode.Linear)) : null;
        using var jpeg = (reduced ?? pixels).Encode(SKEncodedImageFormat.Jpeg, 88);
        return last = jpeg.ToArray();
    }

    public void Dispose()
    {
        closed = true;
        first.TrySetCanceled();
        item.Closed -= Closed;
        if (pool != null) pool.FrameArrived -= Arrived;
        session?.Dispose();
        pool?.Dispose();
        device.Dispose();
    }
}
#endif
