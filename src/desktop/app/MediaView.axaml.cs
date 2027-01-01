using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using System.Text.Json;

namespace Notchscribe.Desktop;

internal static class Choices
{
    internal static void Show(Button target, IEnumerable<(string Label, Action Select)> choices)
    {
        var menu = new MenuFlyout();
        foreach (var choice in choices) Add(menu, choice.Label, choice.Select);
        menu.ShowAt(target);
    }

    internal static void Add(MenuFlyout menu, string label, Action select)
    {
        var item = new MenuItem { Header = label };
        item.Click += (_, _) => select();
        menu.Items.Add(item);
    }
}

public partial class MediaView : UserControl
{
    PreviewDevice? native;
    Window? host;
    Device[] screens = [], mics = [];
    Device source = new("screen:", "Main screen"), mic = new("mic:", "System default");
    enum PreviewState { Expanded, Hidden, Stopped }
    PreviewState preview = PreviewState.Expanded;
    bool Expanded => preview == PreviewState.Expanded;
    bool open, active = true, choosing, requestMic, testing, ready, retriedDisplay;
    int serial, videoId, micId;
    readonly DispatcherTimer testTimeout = new() { Interval = TimeSpan.FromSeconds(20) };
    readonly DispatcherTimer firstFrame = new() { Interval = TimeSpan.FromSeconds(9) };
    bool recording;
    byte[]? lastFrame;
    internal string SourceId => source.id;
    internal string MicrophoneId => mic.id[4..];
    internal void SetRecording(bool enabled, bool finished = false)
    {
        StopTest();
        recording = enabled;
        live = false;
        pending = null;
        Controls();
        if (finished) ResetSource();
        else if (enabled && preview == PreviewState.Stopped) preview = PreviewState.Expanded;
        lastFrame = null;
        RefreshText();
        Restart();
    }
    internal void RecordedFrame(byte[] frame)
    {
        if (!recording || AudioOnly) return;
        lastFrame = frame;
        if (VisiblePreview && !choosing && pending == null) Display(frame);
    }
    internal bool Busy => choosing || requestMic || pending != null;
    internal bool AudioOnly => source.id == "audio";
    internal bool HasFrame => Picture.Source != null;
    internal int FrameCount { get; private set; }
    internal bool Testing => testing;
    internal bool HasDevices => ready && screens.Length > 0 && mics.Length > 0;
    bool VisiblePreview => active && open && Expanded && !AudioOnly;

    public MediaView()
    {
        InitializeComponent();
        testTimeout.Tick += (_, _) => StopTest();
        firstFrame.Tick += (_, _) =>
        {
            if (RetryDisplay()) return;
            StopPreview();
            EmptyState("No video yet. Reselect the screen or window.", true);
        };
        RefreshText();
    }

    internal void Attach(Window window, PreviewDevice device)
    {
        host = window; native = device;
        native.Received = Receive;
        native.Send(Request.Refresh);
    }

    internal void Release()
    {
        open = false; StopPreview(); StopTest();
        native?.Dispose(); native = null;
    }
    internal void SetOpen(bool value, bool userInitiated = true)
    {
        if (open == value) return;
        open = value;
        if (!open) StopTest();
        else if (!recording && userInitiated)
        {
            preview = PreviewState.Expanded;
            RefreshText();
        }
        BeginPreview(refreshDevices: value);
    }
    internal void SetActive(bool value)
    {
        if (value && preview == PreviewState.Stopped)
        {
            preview = PreviewState.Expanded;
            RefreshText();
        }
        else if (value == active) return;
        active = value;
        if (!value) StopTest();
        BeginPreview(refreshDevices: value);
    }

    internal void DisplaysChanged()
    {
        if (open && active && !recording && !Busy) BeginPreview(refreshDevices: true);
    }
    void RefreshText()
    {
        MediaTitle.Text = ActivePreset == null ? "Media" : PresetName(ActivePreset);
        SourceName.Text = source.Kind == "screen" ? ScreenName(source) : source.label;
        MicName.Text = mic.label;
        ToolTip.SetTip(MicButton, mic.label);
        var capture = source.Kind switch
        {
            "audio" => "System audio, no screenshots.",
            "app" when OperatingSystem.IsWindows() => "Front window of this app and its audio (all tabs).",
            "window" when OperatingSystem.IsWindows() => "One window and its app’s audio (all tabs).",
            "app" => "App windows and app audio.",
            "window" => "One window and its app’s audio.",
            "self" => "Preview of the sample window.",
            "missing" => "Last source unavailable. Choose a new one.",
            _ => "Entire screen and system audio."
        };
        ToolTip.SetTip(SourceButton, source.label + "\n" + capture);
        PreviewBox.Height = AudioOnly ? 44 : 252;
        PreviewBox.IsVisible = Expanded;
        PreviewText.Text = Expanded ? "Hide preview" : "Show preview";
        Chevron.Kind = Expanded ? "up" : "down";
    }
    void EmptyState(string message, bool action)
    {
        ChangePreview.IsVisible = false;
        Empty.IsVisible = true;
        Status.Text = message;
        StartPreview.IsVisible = action;
        ScreenIcon.IsVisible = !AudioOnly;
    }
    void TogglePreview(object? sender, RoutedEventArgs e)
    {
        preview = Expanded ? PreviewState.Hidden : PreviewState.Expanded;
        RefreshText();
        BeginPreview(refreshDevices: Expanded);
    }

    void StopPreview()
    {
        // Cancelling a native picker also invalidates its eventual completion callback.
        // Release the temporary hold now, even when devices refresh or the preview folds.
        choosing = false;
        pickingPreset = null;
        Controls();
        videoId = ++serial;
        firstFrame.Stop();
        native?.Send(Request.Stop);
        var old = Picture.Source as Bitmap;
        Picture.Source = null;
        old?.Dispose();
    }
    void BeginPreview(bool refreshDevices = false)
    {
        retriedDisplay = false;
        Restart(refreshDevices);
    }

    bool RetryDisplay()
    {
        // A display ID can expire between enumeration and opening the stream.
        // Resolve it once, never converting a picker grant or a window into a screen.
        if (retriedDisplay || recording || !VisiblePreview || !source.id.StartsWith("screen:")) return false;
        retriedDisplay = true;
        Restart(refreshDevices: true);
        return true;
    }

    void Restart(bool refreshDevices = false)
    {
        StopPreview();
        if (refreshDevices && active && open && !recording && native != null && source.Kind != "self")
        {
            ready = false;
            if (VisiblePreview) EmptyState("Finding displays…", false);
            native.Send(Request.Refresh);
            return; // UpdateDevices restarts with the current source, not a cached display ID.
        }
        if (AudioOnly) { EmptyState("Audio only · No picture", false); return; }
        if (!VisiblePreview || !ready || native == null) return;
        if (recording)
        {
            if (lastFrame != null) Display(lastFrame);
            else EmptyState("Waiting for the first recorded frame…", false);
            return;
        }
        if (source == Missing) { EmptyState("Source unavailable. Choose what to share.", true); return; }
        if (source.needsPicker) { EmptyState("Choose what to share in macOS.", true); return; }
        EmptyState("Connecting to the selected source…", false);
        firstFrame.Start();
        native.Send(Request.Start, videoId, source.id);
    }
    internal void UseFixture(Window window, PreviewDevice device, int id)
    {
        host = window; native = device; native.Received = Receive;
        ready = true;
        // The isolated test display also remains the default between simulated calls.
        screens = [new($"self:{id}", "Studio North · Weekly sync")];
        SelectSource(screens[0]);
        SetOpen(true);
    }
    void RequestPreview(object? sender, RoutedEventArgs e)
    {
        if (source.needsPicker && source.Kind is "screen" or "app" or "window") Pick(source.Kind);
        else SourceMenu(sender, e);
    }
    RecordingPreset? pickingPreset;
    void Pick(string kind, RecordingPreset? preset = null)
    {
        if (Busy || native == null || (recording && !live)) return;
        if (OperatingSystem.IsWindows())
        {
            var targets = WindowsTarget.List().Where(d => d.Kind == kind).ToArray();
            if (targets.Length == 0)
            {
                Choices.Show(SourceButton, [("No available windows · Refresh", () => native?.Send(Request.Refresh))]);
                return;
            }
            Choices.Show(SourceButton, targets.Select(d => (d.label, (Action)(() => SelectSource(d, preset)))));
            return;
        }
        StopPreview(); StopTest();
        preview = PreviewState.Expanded;
        choosing = true;
        pickingPreset = preset;
        Controls(); RefreshText();
        EmptyState("Choose what to preview in macOS…", false);
        native.Send(Request.Start, videoId, "pick:" + kind);
    }

    void Receive(Update kind, int id, byte[] bytes)
    {
        if (kind == Update.Devices)
        {
            UpdateDevices(JsonSerializer.Deserialize<Device[]>(bytes) ?? []);
            return;
        }
        if (kind is Update.Level or Update.MicrophoneFailed or Update.PermissionFinished)
        {
            if (id != micId || !testing) return;
            if (kind == Update.Level) { Level.Value = bytes[0]; return; }
            bool focus = requestMic; requestMic = false;
            if (focus && open) host?.Activate();
            if (kind == Update.MicrophoneFailed) StopTest("Microphone unavailable. Check access and the selected input.");
            else { MicStatus.Text = "Speak to test the level. Stops after 20 seconds."; testTimeout.Start(); }
            return;
        }
        if (id != videoId) return;
        if (choosing && kind is (Update.Chosen or Update.Cancelled or Update.Failed))
        {
            choosing = false;
            Controls();
            if (!open || !active) return;
            host?.Activate();
            if (kind == Update.Chosen && JsonSerializer.Deserialize<Device>(bytes) is { } granted)
            {
                SelectSource(granted, pickingPreset);
            }
            else Restart();
            return;
        }
        if (!VisiblePreview) return;
        firstFrame.Stop();
        if (kind is (Update.NeedsPicker or Update.Failed) && RetryDisplay()) return;
        if (kind == Update.NeedsPicker)
        {
            StopPreview();
            source = source with { needsPicker = true };
            EmptyState("Choose what to show in the live preview.", true);
            return;
        }
        if (kind == Update.Failed)
        {
            StopPreview(); EmptyState("Preview stopped. Select a source to try again.", true); return;
        }
        if (kind == Update.Frame) Display(bytes);
    }

    void Display(byte[] bytes)
    {
        try
        {
            using var stream = new MemoryStream(bytes, false);
            var next = new Bitmap(stream);
            var old = Picture.Source as Bitmap;
            Picture.Source = next; old?.Dispose();
            Empty.IsVisible = false; ChangePreview.IsVisible = true; FrameCount++;
        }
        catch (Exception) { StopPreview(); EmptyState("Could not display this source.", !recording); }
    }

    void MicMenu(object? sender, RoutedEventArgs e) =>
        Choices.Show(MicButton, mics.Select(d => (d.label, (Action)(() => Choose(source, d, ActivePreset, microphoneOnly: true)))));
    void Refresh(object? sender, RoutedEventArgs e) { StopTest(); retriedDisplay = false; native?.Send(Request.Refresh); }
    void Test(object? sender, RoutedEventArgs e)
    {
        if (testing) { StopTest(); return; }
        if (native == null) { StopTest("Device test requires a running demo."); return; }
        testing = requestMic = true; micId = ++serial;
        TestButton.Content = "Stop"; MicFeedback.IsVisible = true; MicStatus.Text = "Waiting for microphone access…";
        native.Send(Request.Test, micId, mic.id[4..]);
    }
    internal void StopTest(string? message = null)
    {
        micId = ++serial; testing = requestMic = false; testTimeout.Stop(); native?.Send(Request.StopTest);
        TestButton.Content = "Test"; MicStatus.Text = message; MicFeedback.IsVisible = message != null; Level.Value = 0;
    }
}
