using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media.Imaging;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Interactivity;

namespace Notchscribe.Desktop;

internal static class RecordingTest
{
    [DllImport("StudioMenu")] static extern int studio_fixture(int action);
    [DllImport("StudioMenu")] static extern void studio_test_outside();

    internal static async void Run(IClassicDesktopStyleApplicationLifetime desktop, PanelHost host, string path)
    {
        Directory.CreateDirectory(path);
        var view = host.Panel.Recording;
        var media = view.Media;
        var log = Path.Combine(path, "recording.log");
        void Log(string text) => File.AppendAllText(log, text + Environment.NewLine);
        void Click(Button b) => b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        void Check(bool value, string message)
        {
            if (!value) throw new Exception(message + " · " + view.ResultText.Text);
            Log("OK " + message);
        }
        async Task Wait(Func<bool> condition, string message)
        {
            for (int i = 0; i < 140 && !condition(); i++) await Task.Delay(100);
            Check(condition(), message);
        }

        try
        {
            int id = studio_fixture(1);
            Check(id > 0, "test window");
            await Task.Delay(350);
            bool recovery = File.Exists(Path.Combine(path, "test-recovery"));
            bool speech = File.Exists(Path.Combine(path, "speech.wav"));
            view.ChooseLanguage(speech ? "Italian" : "Off");
            host.Open();
            media.UseFixture(host.Window, new MacDevice(), id);
            await Wait(() => media.HasFrame, "pre-call preview");
            Check(view.Recognize.IsVisible && view.Recognize.IsChecked == false, "voice matching off by default");
            view.Recognize.IsChecked = true;
            Click(view.StartButton);
            Check(view.VoiceConsent.IsVisible && !view.IsCapturing, "recognition needs consent");
            Click(view.DeclineVoices);
            Check(!view.VoiceConsent.IsVisible && view.Recognize.IsChecked == false, "declining keeps recognition off");
            view.Recognize.IsChecked = true;
            Click(view.AllowVoices);
            Check(!view.VoiceConsent.IsVisible && view.Recognize.IsChecked == true, "opt in for one session");
            Click(view.StartButton);
            Check(view.Starting && view.CancelStart.IsVisible, "can cancel startup");
            Click(view.CancelStart);
            await Wait(() => !view.IsCapturing, "startup cancelled");
            Check(view.Recognize.IsChecked == false, "consent resets after cancellation");
            Check(view.RecordingFolder == null && !view.CancelStart.IsVisible, "no cancelled meeting");
            Click(view.StartButton);
            Check(view.Starting, "starting");
            await Wait(() => !view.Starting, "start resolved");
            Check(view.InCall.IsVisible && view.RecordingFolder != null, "real recording");
            var folder = view.RecordingFolder!;
            Check(Path.GetFullPath(folder).StartsWith(Path.GetFullPath(Path.Combine(path, "meetings")) + Path.DirectorySeparatorChar),
                "isolated recording folder");
            await Wait(() => view.MicLevel.Value > 0 && view.CallLevel.Value > 0, "both audio inputs");
            await Wait(() => media.HasFrame, "preview from recording");
            Check(!media.Level.IsVisible && view.AudioBars.IsVisible && view.MicLevel.IsVisible &&
                view.CallLevel.IsVisible, "one microphone meter and one call meter");
            Check(media.MicButton.IsEnabled && media.SourceButton.IsEnabled, "live input selection");
            using (var picture = new RenderTargetBitmap(
                       new PixelSize((int)view.Bounds.Width * 2, (int)view.Bounds.Height * 2), new Vector(192, 192)))
            {
                picture.Render(view);
                picture.Save(Path.Combine(path, "recording.png"), PngBitmapEncoderOptions.Default);
            }
            await Task.Delay(1100);
            view.Point.Text = "Sample milestone";
            Click(view.MarkButton);
            Check(Mac.studio_test_status(1) == (int)Indicator.Recording, "menu bar controls the recorder");
            await Wait(() => view.Muted && host.Panel.MicIcon.Kind == "mute", "native mute updates the header");
            await Wait(() => view.MicLevel.Value == 0 && view.CallLevel.Value > 0, "mute keeps call audio");
            studio_test_outside();
            await Wait(() => !host.Window.IsVisible && view.IsCapturing, "hide without stopping");
            studio_fixture(3);
            await Task.Delay(2200);
            if (recovery)
            {
                MacRecordingDevice.TestInterruption(false);
                await Wait(() => host.Window.IsVisible && host.Panel.SessionLabel.Text == "Reconnecting…",
                    "system interruption alerts even when hidden");
                await Wait(() => view.IsCapturing && host.Panel.SessionLabel.Text == "Mic off" && view.CallLevel.Value > 0,
                    "same meeting resumes");
                Check(view.RecordingFolder == folder && view.Muted && view.MicLevel.Value == 0 &&
                    File.Exists(Path.Combine(folder, "parti.jsonl")), "resumed microphone remains muted");
            }
            else host.Open();
            await Wait(() => host.Window.IsVisible && media.HasFrame, "reopen recording");
            Click(host.Panel.MuteButton);
            await Wait(() => view.MicLevel.Value > 0, "unmute");
            view.MustInclude.Text = "Local note only";
            view.Point.Text = "Final marker";
            await Task.Delay(1650);
            if (speech)
                await Wait(() => view.Lines.Children.OfType<TextBlock>().Any(line => line.Inlines?.Count >= 2),
                    "live caption in the panel");
            if (recovery) MacRecordingDevice.TestInterruption(true);
            else Click(view.StopButton);
            await Wait(() => !view.IsCapturing, "stop");
            if (recovery)
            {
                Check(view.ResultText.Text!.Contains("macOS sharing menu") && view.Reveal.IsVisible,
                    "explicit system stop stays stopped");
                Check(File.ReadAllLines(Path.Combine(folder, "parti.jsonl")).Length == 1 &&
                    Directory.GetFiles(Path.Combine(folder, "pezzi"), "*.m4a").Length == 4, "joined two parts and kept originals");
            }
            else Check(view.ResultText.Text!.StartsWith("Saved") && view.Reveal.IsVisible, "saved folder available");
            Check(!host.Panel.Draft.IsVisible && !media.HasFrame, "no sample draft or active preview");
            Check(!view.AudioBars.IsVisible && media.Level.IsVisible, "setup microphone test restored");
            foreach (var name in new[] { "meeting.json", "mic.m4a", "call.m4a", "frames.jsonl", "muted.jsonl", "markers.jsonl", "punti.md" })
                Check(new FileInfo(Path.Combine(folder, name)).Length > 0, name);
            Check(File.ReadAllLines(Path.Combine(folder, "frames.jsonl")).Length >= 2, "recorded screen change while hidden");
            if (speech)
                Check(File.ReadAllText(Path.Combine(folder, "sottotitoli.jsonl")).Contains("Call"), "local captions saved");
            Check(File.ReadAllLines(Path.Combine(folder, "muted.jsonl")).Length == 2, "mute transitions");
            Check(File.ReadAllLines(Path.Combine(folder, "markers.jsonl")).Length == 2, "both marks saved");
            Check(File.ReadAllText(Path.Combine(folder, "punti.md")) == "Local note only", "note points");
            Check(!File.Exists(Path.Combine(path, "meetings", ".current.json")), "tracking cleared");
            if (speech)
            {
                var review = host.Panel.Review;
                Check(review.IsVisible, "final transcript panel");
                if (recovery) Check(review.CaptureNotice.IsVisible, "partial recording notice during automatic transcription");
                for (int i = 0; i < 1200 && review.Busy; i++) await Task.Delay(100);
                Check(review.Offer.IsVisible && review.Read.IsVisible, "final speech ready");
                Check(!File.Exists(Path.Combine(folder, "nota-bozza.md")), "no automatic assistant request");
                Click(review.Read);
                await Wait(() => host.Panel.Reader.IsVisible && host.Panel.Reader.Results.ItemCount > 0, "read final transcript");
                Click(host.Panel.Reader.Back);
                Check(review.IsVisible, "back to note generation");
                Click(host.Panel.RecordTab);
            }
            Click(host.Panel.RecordTab);
            await Wait(() => media.HasFrame, "return to Record resumes the isolated preview");
            view.ChooseLanguage("Off");
            Click(view.StartButton);
            await Wait(() => view.InCall.IsVisible && view.RecordingFolder != null, "second meeting");
            var second = view.RecordingFolder!;
            Check(second != folder, "unique recording folder");
            await Wait(() => view.CallLevel.Value > 0, "second meeting audio");
            if (!media.PreviewBox.IsVisible) Click(media.Collapse);
            await Wait(() => media.HasFrame, "second meeting preview");
            var other = studio_fixture(4);
            Check(other > 0 && other != id, "second isolated window");
            await Task.Delay(350);
            media.SelectSource(new Device($"self:{other}", "Sample agenda"));
            await Wait(() => !media.Busy && media.SourceId == $"self:{other}" && media.HasFrame, "switch live window");
            media.SelectSource(new Device("self:0", "Unavailable window"));
            await Wait(() => !media.Busy && media.SourceId == $"self:{other}", "failed switch retains previous selection");
            media.SelectSource(new Device($"self:{id}", "Sample report"));
            await Wait(() => !media.Busy && media.SourceId == $"self:{id}" && media.HasFrame, "return to first window");
            Check(view.RecordingFolder == second && view.IsCapturing && view.CallLevel.Value > 0, "same session and audio");
            if (recovery)
            {
                MacRecordingDevice.TestInterruption(false);
                await Wait(() => host.Panel.SessionLabel.Text == "Reconnecting…", "can cancel a pending restart");
            }
            Click(view.Discard);
            Check(view.Question.IsVisible && view.IsCapturing, "discard needs confirmation");
            Click(view.ConfirmDiscard);
            await Wait(() => !view.IsCapturing, "discarded");
            Check(!Directory.Exists(second) && Directory.Exists(folder) && !view.Reveal.IsVisible, "only new meeting discarded");
            Check(!File.Exists(Path.Combine(path, "meetings", ".current.json")), "tracking cleared after discard");
            Log("PASS");
            studio_fixture(0);
            host.Quit();
        }
        catch (Exception ex)
        {
            Log(ex.ToString());
            studio_fixture(0);
            if (view.IsCapturing) host.Quit(); else desktop.Shutdown(1);
        }
    }
}
