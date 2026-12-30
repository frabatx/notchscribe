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
            if (command == Request.Stop) Requested = null;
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

    internal static void Share(MediaView panel, string label)
    {
        var item = panel.ShareMenu().Items.OfType<MenuItem>().Single(i => i.Header as string == label);
        item.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));
    }

    internal static void Run(Window host, Action<bool, string> check)
    {
        var screen = new Device("screen:1", "Main screen");
        var second = new Device("screen:2", "Second screen");
        var app = new Device("app:sample", "Sample");
        var window = new Device("window:10", "Window");
        var picker = new Picker();
        var panel = new MediaView();
        panel.Attach(host, picker);
        picker.Discover(screen, second, app, window);
        check(picker.Requested == null, "no preview while hidden");
        panel.SetOpen(true);
        check(panel.SourceId == screen.id && picker.Requested == screen.id && panel.PreviewBox.IsVisible,
            "automatic main screen preview on open");
        Share(panel, "Entire screen · Second screen");
        panel.SelectSource(app);
        picker.Discover(screen, second);
        check(!panel.CanRecord && picker.Requested == null, "no implicit display after loss of app");
        picker.Discover(screen, second, app);
        check(panel.SourceId == app.id && picker.Requested == app.id, "refresh keeps the exact source");
        panel.SetOpen(false);
        check(picker.Requested == null, "closing stops preview");
        panel.SetOpen(true);
        check(picker.Requested == app.id, "reopen keeps the current setup");
        panel.ConfigurePresets([new("Team", "Application…", true, true, false), new("Podcast", "Audio only", true, false, false)]);
        Share(panel, "Preset · Podcast");
        check(panel.AudioOnly && picker.Requested == null && panel.PreviewBox.Height == 44, "audio only stops preview");
        Share(panel, "Entire screen · Second screen");
        check(panel.SourceId == second.id && panel.ActivePreset == null, "manual selection clears preset");
        if (OperatingSystem.IsMacOS())
        {
            Share(panel, "Application…");
            check(picker.Requested == "pick:app" && panel.Busy, "single application picker");
            picker.Choose(new("grant:1", "Sample", app.id));
            check(picker.Requested == "grant:1", "preview uses exact app grant");
            Share(panel, "Auto draft · Team");
            picker.Cancel();
            check(!panel.Busy && panel.SourceId == "grant:1" && panel.ActivePreset == null,
                "cancel keeps source and never enables automatic drafts");
            Share(panel, "Auto draft · Team");
            picker.Choose(new("grant:2", "Sample", app.id));
            check(panel.ActivePreset?.WriteNote == true && panel.MediaTitle.Text == "Auto draft · Team",
                "approved preset is visible");
            Share(panel, "Window…");
            check(picker.Requested == "pick:window", "single window picker");
            picker.Choose(new("grant:3", "Window", window.id));
            check(panel.ActivePreset == null && picker.Requested == "grant:3", "window replaces automatic draft preset");
            Share(panel, "Entire screen · Second screen");
        }
        panel.SetRecording(true);
        panel.RecordingStarted();
        check(!panel.ShareMenu().Items.OfType<Separator>().Any(), "presets unavailable during capture");
        var requests = new List<string>();
        panel.ChangeRequested += (source, _) => requests.Add(source);
        panel.SelectSource(app);
        check(panel.Busy && panel.SourceId == second.id, "wait for recorder confirmation");
        panel.ChangeCompleted(true);
        check(panel.SourceId == app.id, "use confirmed source");
        panel.SelectSource(window);
        panel.ChangeCompleted(false);
        check(panel.SourceId == app.id && requests.SequenceEqual([app.id, window.id]), "rejected change keeps app");
        panel.Collapse.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        panel.SetRecording(false, finished: true);
        check(picker.Requested == null, "stop does not restart display capture");
        panel.SetOpen(false);
        panel.SetOpen(true, userInitiated: false);
        check(picker.Requested == null, "interruption alert does not restart display capture");
        panel.SetActive(false);
        panel.SetActive(true);
        check(panel.PreviewBox.IsVisible && panel.SourceId == screen.id && picker.Requested == screen.id,
            "fresh recording defaults to main screen with preview");
        if (OperatingSystem.IsMacOS())
        {
            picker.Discover(screen with { needsPicker = true });
            check(!panel.CanRecord && picker.Requested == null, "no display capture without permission");
            Share(panel, "Entire screen…");
            check(picker.Requested == "pick:screen", "share entire screen without permanent access");
            picker.Choose(new("grant:4", "Main screen", screen.id));
            check(panel.CanRecord && picker.Requested == "grant:4", "granted screen is recordable");
        }
        panel.Release();
    }
}
