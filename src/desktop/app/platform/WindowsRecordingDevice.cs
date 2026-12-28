using Avalonia.Threading;
using Microsoft.VisualBasic.FileIO;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace Notchscribe.Desktop;

internal sealed class WindowsRecordingDevice : IRecordingDevice
{
    readonly WindowsDevice display;
    readonly WindowsReviewService review;
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(125) };
    WindowsMeeting? current;
    WasapiCapture? mic, call;
    string source = "", input = "", folder = "";
    bool cancelled, closing, interrupted;
    double nextPicture;
    CancellationTokenSource? speech;
    Task<WindowsSpeech.Turn[]>? live;
    public event Action<string, string>? State;
    public event Action<byte[]>? Frame;
    public event Action<int, int>? Levels;
    public event Action<TranscriptLine[]>? Captions;

    internal WindowsRecordingDevice(WindowsDevice display, WindowsReviewService review)
    {
        this.display = display;
        this.review = review;
        timer.Tick += (_, _) => Tick();
    }

    public async void Start(string source, string microphone, string locale, bool recognize)
    {
        cancelled = closing = interrupted = false;
        this.source = source;
        input = microphone;
        nextPicture = 0;
        folder = "";
        string problem = "Check your selected microphone, Windows microphone permissions and default audio output.";
        try
        {
            await Task.Run(() =>
            {
                mic = WindowsDevice.Microphone(microphone);
                call = new WasapiLoopbackCapture { WaveFormat = new WaveFormat(WindowsTrack.Rate, 16, 1) };
            });
            if (cancelled) throw new OperationCanceledException();
            problem = "Cannot create a recording in Videos. Check free space and folder access.";
            folder = WindowsMeeting.CreateFolder(review.Paths.Recordings);
            current = new WindowsMeeting(folder, source, locale, recognize);
            problem = "Cannot capture that display. Refresh the display list or choose Audio only.";
            display.Recording(true);
            if (source != "audio") display.Capture(source);
            problem = "Cannot start audio. Check the microphone and the default playback device.";
            current.Clock.Start();
            Begin(mic!, current, true);
            Begin(call!, current, false);
        }
        catch
        {
            closing = true;
            display.Recording(false);
            try
            {
                await Task.Run(StopAudio);
                current?.Dispose();
                // Only an unstarted session owned by this attempt can be removed here.
                if (folder != "") Directory.Delete(folder, true);
            }
            catch { problem = "Startup failed. Check Videos for an incomplete recording."; }
            current = null;
            State?.Invoke(cancelled ? "cancelled" : "failed", cancelled ? "Recording cancelled." : problem);
            return;
        }

        var session = current;
        timer.Start();
        State?.Invoke("started", folder);
        if (closing) return;
        Tick();
        if (closing || locale == "off" || !review.Paths.Models.Installed) return;
        speech = new CancellationTokenSource();
        var token = speech.Token;
        live = Task.Run(() => WindowsSpeech.Read(session.Folder, review.Paths.Models, locale, recognize,
            () => session.Clock.IsRunning, lines => Dispatcher.UIThread.Post(() =>
            {
                if (session == current && !closing) Captions?.Invoke(lines);
            }), token), token);
        try { await live; }
        catch
        {
            if (session == current && !closing)
                State?.Invoke("warning", "Live captions stopped. Audio is still recording.");
        }
    }

    void Begin(WasapiCapture device, WindowsMeeting session, bool microphone)
    {
        var track = microphone ? session.Mic : session.Call;
        device.DataAvailable += (_, e) =>
        {
            if (device != (microphone ? mic : call)) return;
            track.Push(e.Buffer, e.BytesRecorded, session.Time);
        };
        device.RecordingStopped += (_, _) => Dispatcher.UIThread.Post(() =>
        {
            if (session == current && device == (microphone ? mic : call)) Interrupt();
        });
        device.StartRecording();
    }

    void Interrupt()
    {
        if (closing || interrupted) return;
        interrupted = true;
        State?.Invoke("interrupted", "");
    }

    void Tick()
    {
        if (current == null || closing) return;
        try
        {
            double now = current.Time;
            Levels?.Invoke(current.Mic.Meter(now), current.Call.Meter(now));
            if (now < nextPicture) return;
            nextPicture = now + 1;
            if (now > 12 * 3600 || new DriveInfo(Path.GetPathRoot(folder)!).AvailableFreeSpace < 64L * 1024 * 1024)
            { Interrupt(); return; }
            if (source == "audio") return;
            var jpeg = display.Capture(source);
            Frame?.Invoke(jpeg);
            current.Picture(jpeg);
        }
        catch { Interrupt(); }
    }

    public void Change(string source, string microphone)
    {
        if (current == null || closing) return;
        WasapiCapture? next = null;
        try
        {
            if (source != "audio") display.Capture(source);
            if (microphone != input)
            {
                next = WindowsDevice.Microphone(microphone);
                Begin(next, current, true);
            }
        }
        catch
        {
            next?.Dispose();
            State?.Invoke("changeFailed", "Source unavailable. Recording continues with the previous selection.");
            return;
        }
        if (next != null)
        {
            var old = mic;
            mic = next;
            input = microphone;
            old?.Dispose();
        }
        this.source = source;
        nextPicture = 0;
        State?.Invoke("changed", "");
        Tick();
    }

    public void CancelStart() => cancelled = true;
    public void SetMuted(bool muted)
    {
        try { current?.Mute(muted); } catch { Interrupt(); }
    }
    public void Mark(string text)
    {
        try { current?.Mark(text); } catch { Interrupt(); }
    }
    public void ShowFolder()
    {
        try { WindowsPaths.Reveal(folder); } catch { State?.Invoke("warning", "Cannot open the recording folder."); }
    }

    void StopAudio()
    {
        try { mic?.Dispose(); }
        finally { mic = null; call?.Dispose(); call = null; }
    }

    public async void Finish(string points, bool discard)
    {
        if (closing || current == null) return;
        closing = true;
        timer.Stop();
        display.Recording(false);
        var session = current;
        if (discard || interrupted) speech?.Cancel();
        try
        {
            await Task.Run(() =>
            {
                try { StopAudio(); session.Finish(points); }
                finally
                {
                    try { session.Dispose(); }
                    finally { session.Clock.Stop(); }
                }
            });
            if (discard)
            {
                if (live != null) { try { await live; } catch { /* No transcript to keep. */ } }
                FileSystem.DeleteDirectory(folder, UIOption.OnlyErrorDialogs, RecycleOption.SendToRecycleBin, UICancelOption.ThrowException);
            }
            else if (!interrupted && live != null) review.Accept(folder, live);
        }
        catch { interrupted = true; }
        finally
        {
            if (live != null && !live.IsCompleted)
            {
                var old = speech;
                _ = live.ContinueWith(_ => old?.Dispose(), TaskScheduler.Default);
            }
            else speech?.Dispose();
            speech = null;
            live = null;
            current = null;
        }
        if (discard && !Directory.Exists(folder)) State?.Invoke("discarded", "Moved to the Recycle Bin.");
        else if (interrupted) State?.Invoke("partial", discard ? "Could not recycle this recording. Check its folder."
            : "Recording interrupted. Check your devices, free space and the saved tracks.");
        else State?.Invoke("saved", "Recording saved in Videos.");
    }
}
