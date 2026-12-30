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
        foreach (var choice in choices)
        {
            var item = new MenuItem { Header = choice.Label };
            item.Click += (_, _) => choice.Select();
            menu.Items.Add(item);
        }
        menu.ShowAt(target);
    }
}

public partial class MediaView : UserControl
{
    PreviewDevice? native;
    Window? host;
    Device[] screens = [], mics = [];
    Device source = new("screen:", "Main screen"), mic = new("mic:", "System default");
    bool open, active = true, expanded = true, zoomed, choosing, requestMic, testing, ready, windowsEnabled;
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
        if (finished) expanded = false;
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
    internal event Action? Changed;
    bool VisiblePreview => active && open && expanded && !AudioOnly;

    public MediaView()
    {
        InitializeComponent();
        if (OperatingSystem.IsWindows())
        {
            StartPreview.Content = "Show preview";
        }
        testTimeout.Tick += (_, _) => StopTest();
        firstFrame.Tick += (_, _) => { StopPreview(); EmptyState("No video yet. Reselect the screen or window.", true); };
        RefreshText();
    }

    internal void Attach(Window window, PreviewDevice device, SourceHistory? preferences = null)
    {
        history = preferences;
        Sharing.IsVisible = OperatingSystem.IsMacOS() || WindowsTarget.Supported;
        host = window; native = device;
        native.Received = Receive;
        native.Send(Request.Refresh);
    }

    internal void Release()
    {
        open = false; StopPreview(); StopTest();
        native?.Dispose(); native = null;
    }
    internal void SetOpen(bool value)
    {
        if (open == value) return;
        open = value;
        if (!open) StopTest();
        Restart();
    }
    internal void SetActive(bool value)
    {
        if (value == active) return;
        active = value;
        if (!value) StopTest();
        Restart();
    }
    void RefreshText()
    {
        SourceName.Text = source.label;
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
        PreviewBox.Height = AudioOnly ? 44 : zoomed ? 252 : 168;
        PreviewBox.IsVisible = expanded;
        Enlarge.IsVisible = expanded && !AudioOnly && HasFrame;
        Enlarge.Content = zoomed ? "Compact" : "Enlarge";
        PreviewText.Text = expanded ? "Hide preview" : "Show preview";
        Chevron.Kind = expanded ? "up" : "down";
    }
    void EmptyState(string message, bool action)
    {
        ChangePreview.IsVisible = false;
        Empty.IsVisible = true;
        Status.Text = message;
        StartPreview.IsVisible = action;
        ScreenIcon.IsVisible = !AudioOnly;
        Enlarge.IsVisible = false;
    }
    void TogglePreview(object? sender, RoutedEventArgs e)
    {
        expanded = !expanded; RefreshText(); Restart();
    }
    void Zoom(object? sender, RoutedEventArgs e) { zoomed = !zoomed; RefreshText(); }

    void StopPreview()
    {
        // Cancelling a native picker also invalidates its eventual completion callback.
        // Release the temporary hold now, even when devices refresh or the preview folds.
        choosing = false;
        onPicked = null;
        Controls();
        videoId = ++serial;
        firstFrame.Stop();
        native?.Send(Request.Stop);
        var old = Picture.Source as Bitmap;
        Picture.Source = null;
        old?.Dispose();
        Enlarge.IsVisible = false;
    }
    void Restart()
    {
        StopPreview();
        if (AudioOnly) { EmptyState("Audio only · No picture", false); return; }
        if (!VisiblePreview || !ready || native == null) return;
        if (recording)
        {
            if (lastFrame != null) Display(lastFrame);
            else EmptyState("Waiting for the first recorded frame…", false);
            return;
        }
        if (source == Missing) { StartPreview.Content = "Choose source…"; EmptyState("Last source unavailable. Choose what to share.", true); return; }
        if (source.needsPicker) { EmptyState("Choose what to share in macOS.", true); return; }
        if (OperatingSystem.IsWindows() && !windowsEnabled)
        { StartPreview.Content = "Show preview"; EmptyState("Preview the selected source in this panel.", true); return; }
        EmptyState("Connecting to the selected source…", false);
        native.Send(Request.Start, videoId, source.id);
        firstFrame.Start();
    }
    internal void UseFixture(Window window, PreviewDevice device, int id)
    {
        host = window; native = device; native.Received = Receive;
        ready = true;
        Sharing.IsVisible = OperatingSystem.IsMacOS();
        SelectSource(new($"self:{id}", "Studio North · Weekly sync"));
        SetOpen(true);
    }
    void RequestPreview(object? sender, RoutedEventArgs e)
    {
        if (OperatingSystem.IsWindows() && source != Missing) { windowsEnabled = true; Restart(); }
        else if (ready) SourceMenu(sender, e);
        else if (OperatingSystem.IsMacOS()) Pick("screen");
    }
    Action? onPicked;
    void Pick(string kind, Action? selected = null)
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
            Choices.Show(SourceButton, targets.Select(d => (d.label, (Action)(() => { SelectSource(d); selected?.Invoke(); }))));
            return;
        }
        StopPreview(); StopTest();
        expanded = true; choosing = true; onPicked = selected;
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
                var selected = onPicked;
                SelectSource(granted);
                selected?.Invoke();
            }
            else Restart();
            return;
        }
        if (!VisiblePreview) return;
        firstFrame.Stop();
        if (kind == Update.NeedsPicker) { EmptyState("Choose what to show in the live preview.", true); return; }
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
            Empty.IsVisible = false; Enlarge.IsVisible = true; ChangePreview.IsVisible = true; FrameCount++;
        }
        catch (Exception) { StopPreview(); EmptyState("Could not display this source.", !recording); }
    }

    void MicMenu(object? sender, RoutedEventArgs e) =>
        Choices.Show(MicButton, mics.Select(d => (d.label, (Action)(() => Choose(source, d)))));
    void Refresh(object? sender, RoutedEventArgs e) { StopTest(); native?.Send(Request.Refresh); }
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
