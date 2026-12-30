using Avalonia.Controls;
using System.Diagnostics;

namespace Notchscribe.Desktop;

public partial class RecordView
{
    enum Phase { Idle, Starting, Recording, Closing }
    Phase phase;
    bool cancelling, warned, recovering;
    int nextDiskCheck;
    string interruption = "";
    internal const long Reserve = 64L * 1024 * 1024;
    const long LowSpace = 20_000_000_000;
    IRecordingDevice? device;
    readonly Stopwatch elapsed = new();
    TranscriptLine[] live = [];
    internal bool IsCapturing => phase != Phase.Idle;
    internal bool Starting => phase == Phase.Starting;
    internal event Action<bool>? CaptureChanged;
    internal event Action<string, bool, string>? Completed;
    internal event Action? Attention;
    internal event Action<string>? Notification;
    internal string? RecordingFolder { get; private set; }

    internal void AttachRecorder(IRecordingDevice recorder)
    {
        device = recorder;
        StartLabel.Text = "Record";
        ToolTip.SetTip(StartButton, "Record the selected source and microphone to a new local folder.");
        Recognize.IsChecked = false;
        RecognizeText.Text = "Recognize voices on this device for this call";
        AllowVoices.Click += (_, _) => VoiceConsent.IsVisible = false;
        DeclineVoices.Click += (_, _) => Recognize.IsChecked = false;
        DiscardText.Text = OperatingSystem.IsWindows() ? "Move this recording to the Recycle Bin?" : "Move this recording to Trash?";
        StartAnyway.Click += (_, _) => StartRecording(acceptLowSpace: StartAnyway.IsVisible);
        CancelStart.Click += (_, _) => FinishRecording(false);
        Reveal.Click += (_, _) => device.ShowFolder();
        device.State += OnState;
        Media.ChangeRequested += device.Change;
        device.Frame += Media.RecordedFrame;
        device.Levels += (mic, call) =>
        {
            if (!IsCapturing) return;
            MicLevel.Value = Muted ? 0 : mic;
            CallLevel.Value = call;
        };
        device.Captions += lines => { if (IsCapturing) { live = lines; DrawLines(); } };
        RefreshInfo();
    }

    void Feedback(string message, bool folder = false)
    {
        StartAnyway.IsVisible = false;
        ResultText.Text = message;
        Result.IsVisible = message.Length > 0;
        Reveal.IsVisible = folder;
    }

    static string SpaceWarning(long bytes) =>
        $"Only {bytes / 1e9:0.0} GB free. Recording may stop early. Free up space if possible.";

    internal void CheckRecordingSpace()
    {
        nextDiskCheck = seconds + 20;
        if (phase != Phase.Recording || device?.AvailableBytes is not long free) return;
        if (free < Reserve)
        {
            OnState("interrupted", "Insufficient disk space.");
            return;
        }
        if (free >= LowSpace || warned || recovering) return;
        warned = true;
        Feedback(SpaceWarning(free));
        Notification?.Invoke(ResultText.Text!);
        Attention?.Invoke();
    }

    void StartRecording(bool acceptLowSpace = false)
    {
        if (phase != Phase.Idle || Media.Busy || downloading) return;
        if (VoiceConsent.IsVisible) { Feedback("Confirm voice recognition or choose Leave off."); return; }
        if (!Media.CanRecord)
        {
            Feedback("Choose a screen, app or window first.");
            return;
        }
        var space = device!.AvailableBytes;
        if (space is < Reserve)
        {
            Feedback("Not enough disk space to start. Free up space and try again.");
            Attention?.Invoke();
            return;
        }
        warned = space is < LowSpace;
        if (warned && !acceptLowSpace)
        {
            Feedback(SpaceWarning(space!.Value));
            StartAnyway.IsVisible = true;
            Attention?.Invoke();
            return;
        }
        nextDiskCheck = 20;
        interruption = "";
        recovering = false;
        phase = Phase.Starting;
        cancelling = false;
        CancelStart.IsVisible = true;
        CaptureChanged?.Invoke(true);
        RecordingFolder = null;
        markers.Clear();
        live = [];
        MarkText.Text = "Mark moment";
        Feedback("Preparing recording… Allow access if prompted.");
        Setup.IsEnabled = PresetRow.IsEnabled = LanguageButton.IsEnabled = false;
        Media.SetRecording(true);
        var locale = Language.Text switch { "English" => "en_US", "Italian" => "it_IT", _ => "off" };
        device!.Preset = ActivePreset;
        device.Start(Media.SourceId, Media.MicrophoneId, locale, Recognize.IsChecked == true);
    }

    void OnState(string state, string message)
    {
        switch (state)
        {
            case "started":
                RecordingFolder = message;
                phase = Phase.Recording;
                if (StopOnEnd) ResetWatch();
                Media.RecordingStarted();
                CancelStart.IsVisible = false;
                // The native stream can open just before the cancellation reaches it.
                if (cancelling) { FinishRecording(true); return; }
                Feedback(models != null && !models.Installed && Language.Text != "Off"
                    ? "Audio is recording. Install speech models after Stop to transcribe." : "");
                elapsed.Restart();
                seconds = 0;
                PresetRow.IsVisible = Setup.IsVisible = false;
                AudioBars.IsVisible = InCall.IsVisible = true;
                StatusChanged?.Invoke();
                DrawLines();
                timer.Start();
                return;
            case "changed":
            case "changeFailed":
                Media.ChangeCompleted(state == "changed");
                Feedback(message);
                return;
            case "warning":
                Feedback(message);
                Notification?.Invoke(message);
                return;
            case "recovering" when phase == Phase.Recording:
            case "resumed" when phase == Phase.Recording:
                recovering = state == "recovering";
                StatusChanged?.Invoke();
                Media.IsEnabled = !recovering;
                MicLevel.Value = CallLevel.Value = 0;
                interruption = recovering ? "Recording stopped during recovery." : message;
                Feedback(message);
                Notification?.Invoke(message);
                if (recovering) Attention?.Invoke();
                return;
            case "interrupted" when phase == Phase.Recording:
                interruption = message.Length > 0 ? message : "Recording interrupted.";
                Notification?.Invoke(interruption);
                Feedback(interruption);
                Attention?.Invoke();
                FinishRecording(false);
                return;
            case "saved":
            case "recoverable":
            case "partial":
            case "discarded":
            case "cancelled":
            case "failed":
                CancelCountdown();
                phase = Phase.Idle;
                CancelStart.IsVisible = false;
                ResetConsent();
                elapsed.Reset();
                End();
                live = [];
                Lines.Children.Clear();
                AudioBars.IsVisible = false;
                CallLevel.Value = MicLevel.Value = 0;
                Setup.IsEnabled = PresetRow.IsEnabled = LanguageButton.IsEnabled = InCall.IsEnabled = true;
                Media.IsEnabled = true;
                Media.SetRecording(false, finished: state is "saved" or "partial" or "recoverable" or "discarded");
                if (state is "failed" or "discarded") RecordingFolder = null;
                Feedback(message, RecordingFolder != null);
                if (state is "saved" or "partial" or "recoverable" && RecordingFolder != null)
                    Completed?.Invoke(RecordingFolder, state != "partial", state == "saved" ? interruption : message);
                CaptureChanged?.Invoke(false);
                if (state is "failed" or "partial" or "recoverable")
                {
                    Notification?.Invoke(message);
                    Attention?.Invoke();
                }
                return;
        }
    }

    internal void FinishRecording(bool discard)
    {
        if (Starting && !cancelling)
        {
            cancelling = true;
            CancelStart.IsVisible = false;
            Feedback("Cancelling…");
            device!.CancelStart();
            return;
        }
        if (phase != Phase.Recording) return;
        phase = Phase.Closing;
        StatusChanged?.Invoke();
        Media.RecordingEnding();
        timer.Stop();
        if (!discard && !string.IsNullOrWhiteSpace(Point.Text)) Mark(null, null);
        Feedback(discard ? "Discarding…" : (interruption + " Finishing the audio tracks…").Trim());
        InCall.IsEnabled = false;
        device!.Finish(MustInclude.Text?.Trim() ?? "", discard);
    }
}
