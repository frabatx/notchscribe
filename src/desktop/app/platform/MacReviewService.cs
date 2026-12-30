using System.Runtime.InteropServices;
using System.Text.Json;
using Avalonia.Threading;

namespace Notchscribe.Desktop;

internal sealed class MacReviewService : IReviewService
{
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate void Callback(int kind, int token, nint address, int length);
    [DllImport("StudioMenu")]
    static extern void studio_review(Callback callback,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string action,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string folder,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string text);

    readonly Callback callback;
    internal MacReviewService() => callback = Receive;
    internal event Action<string>? NoteDefaults;
    public event Action<string, string, string>? Changed;
    public void Send(string action, string folder, string text) => studio_review(callback, action, folder, text);

    void Receive(int kind, int token, nint address, int length)
    {
        if (length <= 0) return;
        var json = Marshal.PtrToStringUTF8(address, length)!;
        Dispatcher.UIThread.Post(() =>
        {
            var update = JsonSerializer.Deserialize<Dictionary<string, string>>(json)!;
            if (update["state"] == "noteDefaults")
            {
                NoteDefaults?.Invoke(update["message"]);
                return;
            }
            Changed?.Invoke(update["folder"], update["state"], update["message"]);
        });
    }
}
