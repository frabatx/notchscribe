using Avalonia.Controls;
using System.Diagnostics;

namespace Notchscribe.Desktop;

public partial class RecordView
{
    enum Phase { Idle, Starting, Recording, Closing }
    Phase phase;
    bool cancelling;
    IRecordingDevice? device;
    readonly Stopwatch elapsed = new();
    TranscriptLine[] live = [];
    internal bool IsCapturing => phase != Phase.Idle;
    internal bool Starting => phase == Phase.Starting;
    internal event Action<bool>? CaptureChanged;
    internal event Action<string, bool>? Completed;
    internal event Action? Attention;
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
        SessionLabel.Text = "Recording";
        DiscardText.Text = OperatingSystem.IsWindows() ? "Move this recording to the Recycle Bin?" : "Move this recording to Trash?";
        CancelStart.Click += (_, _) => FinishRecording(false);
        Reveal.Click += (_, _) => device.ShowFolder();
        device.State += OnState;
        Media.ChangeRequested += device.Change;
        device.Frame += Media.RecordedFrame;
        device.Levels += (mic, call) =>
        {
            if (!IsCapturing) return;
            MicLevel.Value = mic;
            CallLevel.Value = call;
        };
        device.Captions += lines => { if (IsCapturing) { live = lines; DrawLines(); } };
        RefreshInfo();
    }

    void Feedback(string message, bool folder = false)
    {
        ResultText.Text = message;
        Result.IsVisible = message.Length > 0;
        Reveal.IsVisible = folder;
    }

    void StartRecording()
    {
        if (phase != Phase.Idle || Media.Busy || downloading) return;
        if (VoiceConsent.IsVisible) { Feedback("Confirm voice recognition or choose Leave off."); return; }
        if (!Media.CanRecord)
        {
            Feedback("Choose a screen, app or window first.");
            return;
        }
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
        device!.Start(Media.SourceId, Media.MicrophoneId, locale, Recognize.IsChecked == true);
    }

    void OnState(string state, string message)
    {
        switch (state)
        {
            case "started":
                RecordingFolder = message;
                phase = Phase.Recording;
                Media.RecordingStarted();
                CancelStart.IsVisible = false;
                // The native stream can open just before the cancellation reaches it.
                if (cancelling) { FinishRecording(true); return; }
                Feedback(models != null && !models.Installed && Language.Text != "Off"
                    ? "Audio is recording. Install speech models after Stop to transcribe." : "");
                elapsed.Restart();
                seconds = 0;
                Elapsed.Text = Clock(0);
                PresetRow.IsVisible = Setup.IsVisible = false;
                AudioBars.IsVisible = TimerRow.IsVisible = InCall.IsVisible = true;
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
                return;
            case "interrupted":
                FinishRecording(false);
                return;
            case "saved":
            case "partial":
            case "discarded":
            case "cancelled":
            case "failed":
                phase = Phase.Idle;
                CancelStart.IsVisible = false;
                Recognize.IsChecked = false;
                elapsed.Reset();
                End();
                live = [];
                Lines.Children.Clear();
                AudioBars.IsVisible = false;
                CallLevel.Value = MicLevel.Value = 0;
                Setup.IsEnabled = PresetRow.IsEnabled = LanguageButton.IsEnabled = InCall.IsEnabled = true;
                Media.SetRecording(false, finished: state is "saved" or "partial" or "discarded");
                if (state is "failed" or "discarded") RecordingFolder = null;
                Feedback(message, RecordingFolder != null);
                if (state is "saved" or "partial" && RecordingFolder != null)
                    Completed?.Invoke(RecordingFolder, state == "saved");
                CaptureChanged?.Invoke(false);
                if (state is "failed" or "partial") Attention?.Invoke();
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
        Media.RecordingEnding();
        timer.Stop();
        if (!discard && !string.IsNullOrWhiteSpace(Point.Text)) Mark(null, null);
        Feedback(discard ? "Discarding…" : "Finishing the audio tracks…");
        InCall.IsEnabled = false;
        device!.Finish(MustInclude.Text?.Trim() ?? "", discard);
    }
}
