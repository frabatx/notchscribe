using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Interactivity;

namespace Notchscribe.Desktop;

internal static class SourceTests
{
    sealed class Picker : PreviewDevice
    {
        internal int Token { get; private set; }
        internal string? Requested { get; private set; }
        internal override void Send(Request command, int token = 0, string value = "")
        {
            if (command != Request.Start) return;
            Token = token;
            Requested = value;
        }

        internal void Discover(params Device[] sources) =>
            Received?.Invoke(Update.Devices, 0, JsonSerializer.SerializeToUtf8Bytes(sources));

        internal void Choose(Device selection) =>
            Received?.Invoke(Update.Chosen, Token, JsonSerializer.SerializeToUtf8Bytes(selection));

        internal void Cancel() => Received?.Invoke(Update.Cancelled, Token, []);
    }

    internal static void Run(Window host, string directory, Action<bool, string> check)
    {
        static void Click(Button b) => b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        var screen = new Device("screen:1", "Main screen");
        var second = new Device("screen:2", "Second screen");
        var app = new Device("app:sample", "Sample");
        var window = new Device("window:10", "Window");
        var picker = new Picker();
        var file = Path.Combine(directory, Guid.NewGuid().ToString());
        var history = new SourceHistory(file);
        MediaView Open(params Device[] devices)
        {
            var media = new MediaView();
            media.Attach(host, picker, history);
            media.SetOpen(true);
            picker.Discover(devices);
            return media;
        }
        try
        {
            var panel = Open(screen, second, app, window);
            check(panel.SourceId == screen.id, "first use selects the main screen");
            panel.SelectSource(second);
            panel.SelectSource(app);
            Click(panel.ShareScreen);
            check(panel.SourceId == second.id && panel.PresetLabel == "Full screen", "return to selected display");
            if (OperatingSystem.IsMacOS())
            {
                Click(panel.ShareApp);
                check(picker.Requested == "pick:app" && panel.Busy, "single application picker");
                picker.Choose(new("grant:1", "Sample", app.id));
                check(panel.PresetLabel == "Application" && picker.Requested == "grant:1", "preview uses exact app grant");
                check(history.Read() == app.id, "remember the app, never its picker token");
                panel.Preset("Window…");
                check(picker.Requested == "pick:window", "window preset uses single window picker");
                picker.Cancel();
                check(!panel.Busy && panel.SourceId == "grant:1", "cancel leaves grant intact");
                Click(panel.ShareWindow);
                picker.Choose(new("grant:2", "Window", window.id));
                check(panel.PresetLabel == "Window", "window visible in preset");
                panel.Preset("Full screen");
                check(panel.SourceId == second.id, "preset agrees with share entire screen");
            }
            panel.SetRecording(true);
            panel.RecordingStarted();
            var requests = new List<string>();
            panel.ChangeRequested += (source, _) => requests.Add(source);
            panel.SelectSource(app);
            check(panel.Busy && panel.SourceId == second.id, "wait for recorder confirmation");
            panel.ChangeCompleted(true);
            check(history.Read() == app.id && panel.SourceId == app.id, "remember confirmed source");
            panel.SelectSource(window);
            panel.ChangeCompleted(false);
            check(panel.SourceId == app.id && requests.SequenceEqual([app.id, window.id]), "rejected change keeps app");
            panel.Release();
            panel = Open(screen, app);
            check(panel.SourceId == app.id, "restore last app");
            picker.Discover(screen);
            check(!panel.CanRecord && panel.SourceId == "missing", "no implicit display after loss of app");
            panel.Preset("Audio only");
            panel.Release();
            panel = Open(screen);
            check(panel.AudioOnly, "restore audio only");
            if (OperatingSystem.IsMacOS())
            {
                picker.Discover(new Device("screen:1", "Main screen", needsPicker: true));
                Click(panel.ShareScreen);
                check(picker.Requested == "pick:screen", "share entire screen without permanent access");
                picker.Choose(new("grant:3", "Main screen", screen.id));
                check(panel.CanRecord && panel.PresetLabel == "Full screen", "granted screen is recordable");
            }
            panel.Release();
        }
        finally { File.Delete(file); }
    }
}
