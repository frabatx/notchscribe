using System.Runtime.InteropServices;
using System.Text.Json;
using Avalonia.Threading;

namespace Notchscribe.Desktop;

internal sealed class MacRecordingDevice : IRecordingDevice
{
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate void Callback(int kind, int token, nint address, int length);
    [DllImport("StudioMenu")]
    static extern void studio_record_start(Callback callback, int token, [MarshalAs(UnmanagedType.LPUTF8Str)] string json);
    [DllImport("StudioMenu")]
    static extern void studio_record_command([MarshalAs(UnmanagedType.LPUTF8Str)] string action,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string value);

    [DllImport("StudioMenu")]
    static extern long studio_record_space();
    public long? AvailableBytes => studio_record_space() is long space and >= 0 ? space : null;

    internal static void TestInterruption(bool user) => studio_record_command("testInterruption", user ? "user" : "system");

    readonly Callback callback;
    int session;
    public event Action<string, string>? State;
    public event Action<byte[]>? Frame;
    public event Action<int, int>? Levels;
    public event Action<TranscriptLine[]>? Captions;
    internal MacRecordingDevice() => callback = Receive;

    public RecordingPreset? Preset { get; set; }
    public void Start(string source, string microphone, string locale, bool recognize) =>
        studio_record_start(callback, ++session, JsonSerializer.Serialize(new { source, mic = microphone, locale, recognize, presetName = Preset?.Name, headphones = Preset?.Headphones }));
    public void Change(string source, string microphone) =>
        studio_record_command("change", JsonSerializer.Serialize(new { source, mic = microphone, locale = "" }));
    public void CancelStart() => studio_record_command("cancel", "");
    public void SetMuted(bool muted) => studio_record_command("mute", muted ? "true" : "false");
    public void Mark(string text) => studio_record_command("mark", text);
    public void Finish(string points, bool discard) => studio_record_command(discard ? "discard" : "stop", points);
    public void ShowFolder() => studio_record_command("reveal", "");

    void Receive(int kind, int token, nint address, int length)
    {
        if (length <= 0 || length > 16_000_000) return;
        byte[] bytes = new byte[length];
        Marshal.Copy(address, bytes, 0, length);
        Dispatcher.UIThread.Post(() =>
        {
            if (session != token) return;
            switch (kind)
            {
                case 0:
                    var update = JsonSerializer.Deserialize<Dictionary<string, string>>(bytes)!;
                    State?.Invoke(update["state"], update["message"]);
                    break;
                case 1: Frame?.Invoke(bytes); break;
                case 2 when length == 2: Levels?.Invoke(bytes[0], bytes[1]); break;
                case 3: Captions?.Invoke(JsonSerializer.Deserialize<TranscriptLine[]>(bytes, JsonSerializerOptions.Web)!); break;
            }
        });
    }
}
