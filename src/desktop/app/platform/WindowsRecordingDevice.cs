using Avalonia.Threading;
using NAudio.Wave;

namespace Notchscribe.Desktop;

internal sealed class WindowsRecordingDevice : IRecordingDevice
{
    readonly IWindowsCapture capture;
    readonly WindowsReviewService review;
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(125) };
    WindowsMeeting? current;
    public RecordingPreset? Preset { get; set; }
    IWaveIn? mic, call;
    string source = "", input = "", folder = "";
    bool cancelled, closing, interrupted, changing, reading;
    int revision;
    readonly Queue<double> attempts = new();
    readonly HashSet<IWaveIn> stopped = [];
    string problem = "";
    double lostAt;
    readonly Func<long?> available;
    public long? AvailableBytes => available();
    long? FreeSpace()
    {
        try { return new DriveInfo(Path.GetPathRoot(review.Paths.Recordings)!).AvailableFreeSpace; }
        catch (Exception ex) when (ex is IOException or ArgumentException or UnauthorizedAccessException) { return null; }
    }
    double nextPicture;
    CancellationTokenSource? speech;
    Task<WindowsSpeech.Turn[]>? live;
    public event Action<string, string>? State;
    public event Action<byte[]>? Frame;
    public event Action<int, int>? Levels;
    public event Action<TranscriptLine[]>? Captions;

    internal WindowsRecordingDevice(IWindowsCapture capture, WindowsReviewService review, Func<long?>? space = null)
    {
        this.capture = capture;
        this.review = review;
        available = space ?? FreeSpace;
        timer.Tick += (_, _) => Tick();
    }

    public async void Start(string source, string microphone, string locale, bool recognize)
    {
        cancelled = closing = interrupted = changing = reading = false;
        revision++;
        attempts.Clear();
        stopped.Clear();
        this.problem = "";
        this.source = source;
        input = microphone;
        nextPicture = 0;
        folder = "";
        string problem = "Check your selected microphone, Windows microphone permissions and default audio output.";
        try
        {
            mic = await Task.Run(() => capture.OpenMicrophone(microphone));
            if (cancelled) throw new OperationCanceledException();
            if (WindowsTarget.Parse(source) != null)
            {
                problem = "Cannot isolate audio for this application. Check the selected window and Windows version.";
            }
            call = await Task.Run(() => capture.OpenOutput(source));
            if (cancelled) throw new OperationCanceledException();
            problem = "Cannot create a recording in Videos. Check free space and folder access.";
            folder = WindowsMeeting.CreateFolder(review.Paths.Recordings);
            current = new WindowsMeeting(folder, source, locale, recognize, Preset, review.Owner);
            problem = "Cannot capture that source. Restore the window or refresh the source list.";
            capture.Recording(true);
            if (source != "audio") await capture.Capture(source);
            if (cancelled) throw new OperationCanceledException();
            problem = "Cannot start audio. Check the microphone and the default playback device.";
            current.Clock.Start();
            Begin(mic!, current, true);
            Begin(call!, current, false);
        }
        catch
        {
            closing = true;
            capture.Recording(false);
            try
            {
                try { await Task.Run(StopAudio); }
                finally { current?.Dispose(); }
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

    void Begin(IWaveIn device, WindowsMeeting session, bool microphone)
    {
        var track = microphone ? session.Mic : session.Call;
        device.DataAvailable += (_, e) =>
        {
            if (device != (microphone ? mic : call)) return;
            try { track.Push(e.Buffer, e.BytesRecorded, session.Time); }
            catch (Exception ex) when (ex is IOException or ObjectDisposedException)
            {
                Dispatcher.UIThread.Post(() =>
                {
                    if (current == session) Interrupt("Cannot write audio. Check free disk space.");
                });
            }
        };
        device.RecordingStopped += (_, _) => Dispatcher.UIThread.Post(() =>
        {
            if (session == current && device == (microphone ? mic : call)) Lost(device, session.Time);
        });
        device.StartRecording();
    }

    void Lost(IWaveIn device, double now)
    {
        if (closing || interrupted || !stopped.Add(device) || stopped.Count > 1) return;
        while (attempts.TryPeek(out var time) && now - time >= 120) attempts.Dequeue();
        if (attempts.Count >= 3) { Interrupt("Audio interrupted. Automatic retry limit reached."); return; }
        attempts.Enqueue(now);
        lostAt = now;
        State?.Invoke("recovering", "Audio interrupted. Trying the same device in 2 seconds…");
    }

    // Only restart the original WASAPI endpoint. Meter() pads the lost interval with silence.
    // The timer is stopped synchronously on Stop or Discard, so a late restart cannot run.
    void Resume(WindowsMeeting meeting)
    {
        try
        {
            foreach (var device in stopped) device.StartRecording();
            double now = meeting.Time;
            meeting.Gap(lostAt, now, stopped.Contains(mic!), stopped.Contains(call!));
            stopped.Clear();
            State?.Invoke("resumed", $"Audio resumed in the same meeting. Gap of about {now - lostAt:0} s.");
        }
        catch { Interrupt("Audio interrupted. Could not restart the selected device."); }
    }

    void Interrupt(string reason = "Recording interrupted. Check your devices and free space.")
    {
        if (closing || interrupted) return;
        interrupted = true;
        problem = reason;
        State?.Invoke("interrupted", reason);
    }

    async void Tick()
    {
        if (current == null || closing || interrupted) return;
        int generation = revision;
        try
        {
            double now = current.Time;
            Levels?.Invoke(current.Mic.Meter(now), current.Call.Meter(now));
            if (now >= nextPicture || (stopped.Count > 0 && now - lostAt >= 2))
            {
                if (AvailableBytes is < RecordView.Reserve) { Interrupt("Insufficient disk space."); return; }
                if (now > 12 * 3600) { Interrupt("The 12-hour recording limit was reached."); return; }
            }
            if (stopped.Count > 0 && now - lostAt >= 2) Resume(current);
            if (closing || interrupted || reading || now < nextPicture) return;
            nextPicture = now + 1;
            if (source == "audio") return;
            reading = true;
            byte[] jpeg;
            try { jpeg = await capture.Capture(source); }
            finally { if (revision == generation) reading = false; }
            if (closing || interrupted || revision != generation || current == null) return;
            current.Picture(jpeg);
            Frame?.Invoke(jpeg);
        }
        catch
        {
            if (revision == generation) Interrupt("Capture interrupted. Check the selected source and available disk space.");
        }
    }

    public async void Change(string source, string microphone)
    {
        if (current == null || closing || interrupted || changing) return;
        if (stopped.Count > 0) { State?.Invoke("changeFailed", "Wait for audio to resume."); return; }
        var session = current;
        changing = true;
        IWaveIn? next = null, output = null;
        try
        {
            if (source != "audio") await capture.Capture(source);
            if (WindowsTarget.Parse(source) != WindowsTarget.Parse(this.source))
                output = await Task.Run(() => capture.OpenOutput(source));
            if (session != current || closing || interrupted || stopped.Count > 0) throw new OperationCanceledException();
            if (microphone != input)
            {
                next = capture.OpenMicrophone(microphone);
                Begin(next, session, true);
            }
            if (output != null) Begin(output, session, false);
        }
        catch
        {
            next?.Dispose();
            output?.Dispose();
            if (session != current || closing || interrupted) return;
            changing = false;
            capture.Retain(this.source);
            State?.Invoke("changeFailed", "Source unavailable. Recording continues with the previous selection.");
            return;
        }
        changing = false;
        revision++;
        reading = false;
        if (output != null)
        {
            var old = call;
            call = output;
            old?.Dispose();
        }
        if (next != null)
        {
            var old = mic;
            mic = next;
            input = microphone;
            old?.Dispose();
        }
        this.source = source;
        capture.Retain(source);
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
        capture.Recording(false);
        var session = current;
        var lostMic = mic;
        var lostCall = call;
        bool finalized = false;
        if (discard || interrupted) speech?.Cancel();
        try
        {
            await Task.Run(() =>
            {
                try
                {
                    StopAudio();
                    if (stopped.Count > 0) session.Gap(lostAt, session.Time, stopped.Contains(lostMic!), stopped.Contains(lostCall!));
                    session.Finish(points);
                    finalized = session.Mic.Samples > 0 && session.Call.Samples > 0;
                }
                finally
                {
                    try { session.Dispose(); }
                    finally { session.Clock.Stop(); }
                }
            });
            if (discard)
            {
                if (live != null) { try { await live; } catch { /* No transcript to keep. */ } }
                capture.Recycle(folder);
            }
            else if (!interrupted && live != null) review.Accept(folder, live);
        }
        catch
        {
            interrupted = true;
            finalized = false;
            problem = "Could not finish saving. Check your recording folder.";
        }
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
        else if (discard) State?.Invoke("partial", "Could not recycle this recording. Check its folder.");
        else if (interrupted) State?.Invoke(finalized ? "recoverable" : "partial", problem);
        else State?.Invoke("saved", "Recording saved in Videos.");
    }
}
