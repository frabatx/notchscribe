using Avalonia.Threading;
using System.Runtime.InteropServices;

namespace Notchscribe.Desktop;

internal record Device(string id, string label, string? key = null, bool needsPicker = false)
{
    internal string Identity => key ?? id;
    internal string Kind => Identity.Split(':', 2)[0];
}
internal enum Update { Devices, Frame, Failed, Chosen, Cancelled, NeedsPicker, Level, MicrophoneFailed, PermissionFinished }
internal enum Request { Refresh, Start, Stop, Test, StopTest, Dispose, RetainGrant }

internal abstract class PreviewDevice : IDisposable
{
    internal Action<Update, int, byte[]>? Received;
    internal abstract void Send(Request command, int token = 0, string value = "");
    protected void Deliver(Update kind, int token, byte[]? data = null) =>
        Dispatcher.UIThread.Post(() => Received?.Invoke(kind, token, data ?? []));
    public void Dispose()
    {
        Received = null;
        Send(Request.Dispose);
    }
}

internal sealed class MacDevice : PreviewDevice
{
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate void Callback(int kind, int token, nint address, int length);
    [DllImport("StudioMenu")] static extern void studio_media(Callback callback);
    [DllImport("StudioMenu")]
    static extern void studio_request(int command, int token,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string source);
    readonly Callback callback;
    internal MacDevice()
    {
        callback = (kind, token, address, length) =>
        {
            if (length < 0 || length > 16_000_000) return;
            byte[] data = new byte[length];
            if (length > 0) Marshal.Copy(address, data, 0, length);
            Deliver((Update)kind, token, data);
        };
        studio_media(callback);
    }
    internal override void Send(Request command, int token = 0, string value = "") => studio_request((int)command, token, value);
}
