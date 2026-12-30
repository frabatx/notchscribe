using System.Text.Json;
using NAudio.Wave;
using Avalonia.Controls;
using Avalonia.Interactivity;

namespace Notchscribe.Desktop;

internal static class WindowsRecordingTests
{
    static void Check(bool ok, string description)
    {
        if (!ok) throw new InvalidDataException(description);
        Console.WriteLine("OK " + description);
    }

    internal static async Task Run(string? fixture = null)
    {
        var root = Directory.CreateTempSubdirectory("recording-");
        try
        {
            var paths = new WindowsPaths(Path.Combine(root.FullName, "Videos"), Path.Combine(root.FullName, "Data"));
            var review = new WindowsReviewService(paths);
            string Create() => WindowsMeeting.CreateFolder(paths.Recordings);
            var first = Create();
            var audio = Enumerable.Repeat((byte)32, 3200).ToArray();
            using (var meeting = new WindowsMeeting(first, "audio", "en_US", false))
            {
                meeting.Mic.Push(audio, audio.Length, 0.1);
                meeting.Mute(true);
                meeting.Mic.Push(audio, audio.Length, 0.2);
                meeting.Call.Push(audio, audio.Length, 0.5);
                meeting.Mic.Mute(false, 0.3);
                meeting.Mic.Push(audio, audio.Length, 0.35);
                meeting.Mic.Push(audio, audio.Length, 0.5);
                meeting.Mark("Check the demo");
                meeting.Finish("Test point");
            }
            byte[] Track(string name)
            {
                using var wav = new WaveFileReader(Path.Combine(first, name + ".wav"));
                var data = new byte[wav.Length];
                wav.ReadExactly(data);
                return data;
            }
            var mic = Track("mic");
            var call = Track("call");
            Check(mic.Length == 16000 && call.Length == mic.Length, "aligned 16 kHz PCM tracks");
            Check(mic[0] == 32 && mic.Skip(3200).Take(9600).All(x => x == 0) && mic[^1] == 32, "mute and resume boundary");
            Check(call.Take(12800).All(x => x == 0) && call[^1] == 32, "silent loopback gap");
            Check(!Directory.Exists(Path.Combine(first, "frames")) && File.ReadAllText(Path.Combine(first, "punti.md")) == "Test point",
                "audio only and typed points");

            var vector = new float[256];
            vector[0] = 1;
            WindowsSpeech.Turn[] speech = Enumerable.Range(0, 8).Select(i =>
                new WindowsSpeech.Turn(i * 8, 8, false, "Demo speech.", vector)).ToArray();
            await review.Save(first, [new(0, 1, true, "Testing.", null), .. speech]);
            string Markdown(string dir) => File.ReadAllText(Path.Combine(dir, "transcript.md"));
            Check(Markdown(first).Contains("Check the demo") && Markdown(first).Contains("**You**") &&
                Markdown(first).Contains("**Call**") && !Directory.Exists(paths.Data), "consent off ignores even supplied voiceprints");
            var second = Create();
            using (var meeting = new WindowsMeeting(second, "screen:0,0", "it_IT", true))
            {
                meeting.Picture([1, 2]);
                meeting.Picture([1, 2]);
                meeting.Finish("");
            }
            Check(first != second && Directory.GetFiles(Path.Combine(second, "frames")).Length == 1, "unique sessions and frame deduplication");
            Check(await review.Save(second, speech) == "ready" && Markdown(second).Contains("Voice 1"), "anonymous call speaker");
            Check(!File.ReadAllText(Path.Combine(second, "engine.json")).Contains("vector"), "no embeddings in meeting exports");
            Task<JsonElement> People(string action, string id = "", string name = "") =>
                review.Run(new { action, session = Path.GetFileName(second), id, name, all = true });
            var group = (await People("peopleList")).GetProperty("groups")[0];
            Check(group.GetProperty("learns").GetBoolean() && group.GetProperty("canPlay").GetBoolean(), "eligible unknown speaker and clip");
            string key = group.GetProperty("id").GetString()!;
            var named = await People("peopleName", key, "Test Speaker");
            Check(named.GetProperty("people").GetArrayLength() == 1 && Markdown(second).Contains("**Test Speaker**"),
                "name a speaker and learn locally");
            var third = Create();
            using (var meeting = new WindowsMeeting(third, "audio", "en_US", true)) meeting.Finish("");
            await review.Save(third, speech);
            await using (var stream = File.OpenRead(Path.Combine(third, "transcript.md")))
                Check((await DesktopCore.ReadTranscriptAsync(stream)).First().Speaker == "Test Speaker", "known voice in a later call");
            await People("peopleRename", "Test Speaker", "New Speaker");
            Check((await People("peopleForget", "New Speaker")).GetProperty("people").GetArrayLength() == 0, "rename and forget");
            Check(!paths.Models.Installed, "no automatic model download");
            Check(WindowsFinal.Words([], null, 0, false).Length == 0, "silent segment without timestamps");
            const int frame = 1280, pause = 150 * frame, goal = 162 * frame;
            string path = Path.Combine(root.FullName, "boundary.wav");
            using (var wav = new WaveFileWriter(path, new WaveFormat(16000, 16, 1)))
            {
                var samples = Enumerable.Repeat((byte)30, 375 * frame * 2).ToArray();
                Array.Clear(samples, (pause - frame) * 2, 4 * frame);
                wav.Write(samples, 0, samples.Length);
            }
            using var input = new WaveFileReader(path);
            Check(WindowsFinal.Next(input, 0, goal) == pause && WindowsFinal.Next(input, pause, goal * 2) == goal * 2,
                "prefer a pause, return to the nominal stride on continuous audio");
            CheckOverlap();
            CheckQuietReplies();
            CheckModelUpgrade(Path.Combine(root.FullName, "upgrade"));
            await CheckSourcesAndSpeech(paths, review);
            if (fixture != null) await TestModels(paths, fixture);
            Console.WriteLine("PASS");
        }
        finally { root.Delete(true); }
    }

    static void CheckModelUpgrade(string folder)
    {
        Directory.CreateDirectory(folder);
        var models = new WindowsModels(folder);
        void Touch(string file) => File.WriteAllBytes(models[file], []);
        Touch("encoder.int8.onnx");
        Touch("tokens.txt");
        Touch("decoder.onnx");
        Touch("joiner.int8.onnx");
        Check(models.InstalledFinal == null, "never mix files from incomplete decoder pairs");
        Touch("decoder.int8.onnx");
        var previous = models.InstalledFinal;
        Check(previous is { MixedPrecision: false } && previous.FinalDecoder == models["decoder.int8.onnx"],
            "partial upgrade keeps the installed INT8 pair available");
        Touch("joiner.onnx");
        var upgraded = models.InstalledFinal;
        Check(upgraded is { MixedPrecision: true } && upgraded.FinalDecoder == models["decoder.onnx"] &&
            previous!.FinalJoiner == models["joiner.int8.onnx"], "snapshot the decoder pair for each transcription");
        Check(!upgraded!.Verified() && !previous!.Verified(), "reject corrupted files before decoding");
        Touch(WindowsModels.Vad);
        Check(upgraded.VerifiedVad == null, "never load an unverified voice detector");
    }

    static void CheckQuietReplies()
    {
        const int rate = WindowsTrack.Rate;
        var samples = new float[2 * rate];
        var first = new WindowsFinal.Word("Thank", 301.0, 301.2, true);
        var second = new WindowsFinal.Word("you", 301.4, 301.6, true);
        const long offset = 300L * rate;
        samples[0] = 0.06f;
        Check(!WindowsMicrophone.ShortReply(samples, offset, [first]), "a distant click cannot support a word");
        samples[rate] = -0.035f;
        Check(WindowsMicrophone.ShortReply(samples, offset, [first]) &&
            !WindowsMicrophone.ShortReply(samples, offset, [first, second]), "each reply needs local audio");
        samples[rate * 3 / 2] = 0.04f;
        Check(WindowsMicrophone.ShortReply(samples, offset, [first, second]) &&
            !WindowsMicrophone.ShortReply(samples, offset, [first, second, second]),
            "preserve a short reply without admitting an unsupported phrase");
    }

    static void CheckOverlap()
    {
        static WindowsFinal.Word W(string text, double start) => new(text, start, start + 0.08, false);
        static string Join(WindowsFinal.Word[] left, WindowsFinal.Word[] right, double rightStart = 9)
        {
            var (keep, skip) = WindowsFinal.Align(left, right, 10, rightStart);
            return string.Join(" ", left.Take(keep).Concat(right.Skip(skip)).Select(w => w.Text));
        }
        var first = WindowsFinal.Words(["▁lead", "ing", "▁earlier"], [1f, 1.08f, 10.1f], 0, false);
        var second = WindowsFinal.Words(["▁later", "▁word"], [0.8f, 1.3f], 9 * 16000, false);
        Check(Join(first, second) == "leading word", "unmatched windows fall back to whole words at the midpoint");
        Check(Join([W("possiamo", 9.5), W("modificare,", 9.92)], [W("Modificare", 10.16), W("dopo", 10.7)]) ==
              "possiamo Modificare dopo", "timestamp drift does not duplicate a word");
        Check(Join([W("do", 9.5), W("not", 10.08)], [W("not", 9.84), W("send", 10.3)]) ==
              "do not send", "timestamp drift does not drop a negation");
        Check(Join([W("no", 9.72), W("no", 10.1)], [W("No", 9.8), W("no", 10.18)]) ==
              "no no", "preserve a deliberate repetition");
        Check(Join([W("no", 9.76), W("no", 10.1)], [W("no", 9.95), W("no", 10.35)]) ==
              "no no", "match the same occurrence even when the other one is closer");
        Check(Join([W("yes", 9.6)], [W("yes", 10.4)]) == "yes yes", "distinct occurrences outside the drift limit");
        Check(Join([], [W("start", 10.2)]) == "start" && Join([W("end", 9)], []) == "end",
            "speech next to a silent window");
        Check(WindowsFinal.Align([W("go", 9.9)], [W("go", 10.1) with { Mic = true }], 10, 9) == (1, 0),
            "different speakers on separate tracks can say the same word");
        var early = new[] { W("last", 9.68), W("Friday?", 9.92) with { End = 10.16 } };
        var late = new[] { W("Last", 10.24), W("week.", 10.64) };
        Check(Join(early, late, 9.76) == "last week.", "avoid a truncated guess at a short overlap");
        Check(Join(early, late) == "last Friday? Last week.", "keep separate phrases outside a short overlap");
        var delayed = WindowsFinal.Words(["▁we", "ek", "."], [1f, 1.32f, 7.28f], 0, false);
        Check(delayed.Single().Text == "week." && Math.Abs(delayed[0].End - 1.4) < 0.001,
            "late punctuation does not move speech into another turn");
    }

    static async Task CheckSourcesAndSpeech(WindowsPaths paths, WindowsReviewService review)
    {
        var target = new WindowsTarget(25, 999, 44);
        Check(WindowsTarget.Parse(target.Id) == target && WindowsTarget.Parse("app:25:999")?.Window == 0 &&
            WindowsTarget.Parse("audio") == null && WindowsTarget.Parse("screen:0,0") == null, "specific capture identities");
        foreach (var bad in new[] { "window:25:999:0", "app:25", "app:25:0", "missing" })
        {
            try { WindowsTarget.Parse(bad); throw new Exception("Invalid source accepted"); }
            catch (InvalidDataException) { }
        }

        const int width = 480, height = 300;
        using var bitmap = new SkiaSharp.SKBitmap(width, height, SkiaSharp.SKColorType.Rgba8888, SkiaSharp.SKAlphaType.Opaque);
        using var canvas = new SkiaSharp.SKCanvas(bitmap);
        using var outline = new SkiaSharp.SKPaint { Color = new(144, 120, 239), IsStroke = true, StrokeWidth = 4 };
        canvas.Clear(SkiaSharp.SKColors.Black);
        WindowsScreen.Label[] lines = [new("Alex Miller", 50, 215, 120, 22), new("Private Chat", 30, 265, 115, 20)];
        Check(await WindowsScreen.Identify(width, height, bitmap.Bytes, lines) == null, "ignore a chat without a speaker tile");
        canvas.DrawRect(30, 20, 400, 230, outline);
        string? active = await WindowsScreen.Identify(width, height, bitmap.Bytes, lines);
        Check(active == "Alex Miller", "shared detector accepts only the highlighted tile label");
#if WINDOWS
        using (var ocr = WindowsScreen.Open())
        {
            using var font = new SkiaSharp.SKFont(SkiaSharp.SKTypeface.Default, 30);
            using var paint = new SkiaSharp.SKPaint { Color = SkiaSharp.SKColors.White, IsAntialias = true };
            canvas.DrawText("Alex Miller", 50, 235, SkiaSharp.SKTextAlign.Left, font, paint);
            using var encoded = bitmap.Encode(SkiaSharp.SKEncodedImageFormat.Jpeg, 90);
            Check(await WindowsScreen.ReadFrame(ocr, bitmap, encoded.ToArray()) == active, "Windows OCR and shared tile detection");
        }
#endif
        canvas.Clear(SkiaSharp.SKColors.Black);
        using var tile = new SkiaSharp.SKPaint { Color = new(140, 155, 140) };
        canvas.DrawRect(30, 20, 400, 230, tile);
        tile.Color = new(168, 199, 250);
        canvas.DrawCircle(410, 40, 9, tile);
        tile.Color = new(4, 33, 75);
        foreach (int x in new[] { 405, 409, 413 }) canvas.DrawRect(x, 36, 2, 8, tile);
        Check(await WindowsScreen.Identify(width, height, bitmap.Bytes, lines) == active, "Meet badge and tile edge");
        string Create(bool consent)
        {
            var folder = WindowsMeeting.CreateFolder(paths.Recordings);
            using var meeting = new WindowsMeeting(folder, target.Id, "en_US", consent);
            meeting.Finish("");
            File.WriteAllLines(Path.Combine(folder, "frames.jsonl"), Enumerable.Range(1, 3)
                .Select(i => JsonSerializer.Serialize(new { time = i, file = $"frames/{i:000000}.jpg" })));
            return folder;
        }
        var observations = Enumerable.Range(1, 3).Select(i => new WindowsScreen.Observation(i, active)).ToList();
        var screen = new WindowsScreen.Scan(observations);
        var vector = new byte[1024];
        BitConverter.GetBytes(1f).CopyTo(vector, 0);
        var remote = new { mic = false, start = 0d, duration = 6, text = "Meet me tomorrow", vector };
        var local = new { mic = true, start = 0.12, duration = 6, text = "Meet me tomorrow!" };
        var untimed = Create(true);
        await review.Run(new { action = "transcribe", session = Path.GetFileName(untimed), duration = 7, screen,
            turns = new object[] { remote, local } });
        var text = File.ReadAllText(Path.Combine(untimed, "transcript.md"));
        Check(text.Contains("**Alex Miller**") && !text.Contains("**You**"), "repeated tile votes and exact Whisper echo");
        var other = new byte[1024];
        BitConverter.GetBytes(1f).CopyTo(other, sizeof(float));
        var second = new { mic = false, start = 5d, duration = 4, text = "Another voice", vector = other };
        var timed = Create(true);
        WindowsFinal.Word[] turnWords = [
            new("First", 1, 1.1, false), new("Together", 5.2, 5.3, false),
            new("Yes", 5.4, 5.5, true), new("Second", 8, 8.1, false), new("Later", 15, 15.1, false)
        ];
        await review.Run(new { action = "transcribe", session = Path.GetFileName(timed), duration = 16, screen,
            turns = new object[] { remote, local, second }, words = turnWords });
        using (var engine = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(timed, "engine.json"))))
        {
            var labels = engine.RootElement.GetProperty("utterances").EnumerateArray()
                .Select(u => u.GetProperty("speaker").GetString()).ToArray();
            Check(labels.SequenceEqual(["S1", "output", "M1", "S2", "output"]) &&
                  File.ReadAllText(Path.Combine(timed, "transcript.md")).Contains("**Alex Miller**"),
                "preserve named and local words, leave overlapped and distant speech on Call");
        }
        var unverified = Create(true);
        var shortReply = new { mic = false, start = 1.9, duration = 0.3, text = "OK" };
        await review.Run(new { action = "transcribe", session = Path.GetFileName(unverified), duration = 7, screen,
            turns = new object[] { remote, shortReply } });
        Check(!File.ReadAllText(Path.Combine(unverified, "transcript.md")).Contains("**Alex Miller**"),
            "a tile shown during another unrecognized reply cannot vote for a voice");
        foreach (double lag in new[] { 0.12, -0.12, 0, 1.5 })
        {
            var folder = Create(false);
            var words = new List<WindowsFinal.Word>();
            foreach (var (word, i) in new[] { "Meet", "me", "tomorrow" }.Select((word, i) => (word, i)))
            {
                var start = 1 + i * 0.3;
                words.Add(new(word, start, start + 0.2, false));
                words.Add(new(word, start + lag, start + lag + 0.2, true));
            }
            words.Add(new("Yes", 5, 5.2, false));
            words.Add(new("Yes", 5.12, 5.32, true));
            await review.Run(new { action = "transcribe", session = Path.GetFileName(folder), words, duration = 7, screen,
                turns = new object[] { remote, local } });
            using var engine = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(folder, "engine.json")));
            var result = engine.RootElement;
            Check(result.GetProperty("words").GetArrayLength() == (lag == 0.12 ? 5 : 8) &&
                result.GetProperty("speaking").GetArrayLength() == 0, $"echo direction, short reply and consent at lag {lag}");
        }
    }

    sealed class Track : IWaveIn
    {
        public WaveFormat WaveFormat { get; set; } = new(16000, 16, 1);
        public event EventHandler<WaveInEventArgs>? DataAvailable;
        public event EventHandler<StoppedEventArgs>? RecordingStopped;
        internal bool Running, Fail;
        internal int Starts;
        public void StartRecording()
        {
            Starts++;
            if (Fail) throw new IOException();
            Running = true;
            DataAvailable?.Invoke(this, new WaveInEventArgs(new byte[320], 320));
        }
        public void StopRecording() { Running = false; RecordingStopped?.Invoke(this, new StoppedEventArgs()); }
        public void Dispose() => StopRecording();
    }

    sealed class CaptureFixture : PreviewDevice, IWindowsCapture
    {
        internal byte[]? PreviewFrame { get; init; }
        internal Track? Input, Output;
        internal int Pictures;
        internal bool Active;
        internal readonly ManualResetEventSlim AllowStart = new();
        public IWaveIn OpenMicrophone(string id)
        {
            if (!AllowStart.Wait(TimeSpan.FromSeconds(5))) throw new TimeoutException();
            return Input = new Track();
        }
        public Task<IWaveIn> OpenOutput(string source)
        {
            if (source == "app:2:33") throw new InvalidOperationException();
            return Task.FromResult<IWaveIn>(Output = new Track());
        }
        public void Retain(string id) { }
        public void Recording(bool active) => Active = active;
        public void Recycle(string folder) => Directory.Move(folder, folder + ".recycled");
        public Task<byte[]> Capture(string id)
        {
            if (id is not ("screen:1" or "app:2:33" or "window:2:33:44")) throw new InvalidOperationException();
            Pictures++;
            return Task.FromResult<byte[]>([1, 2]);
        }
        internal override void Send(Request command, int token = 0, string value = "")
        {
            if (command == Request.Start && PreviewFrame != null)
                Deliver(Update.Frame, token, PreviewFrame);
            if (command == Request.Refresh)
                Received?.Invoke(Update.Devices, 0, JsonSerializer.SerializeToUtf8Bytes(
                    new Device[] { new("screen:1", "Test screen"), new("mic:", "Test microphone") }));
        }
    }

    // Exercise the real setup controls in the renderer without opening hardware.
    internal static void AttachDevices(Window host, RecordView record, string directory)
    {
        // The simulated monitor contains only the synthetic settings window.
        var fake = new CaptureFixture { PreviewFrame = File.ReadAllBytes(Path.Combine(directory, "settings-light.png")) };
        var paths = new WindowsPaths(Path.Combine(directory, "Videos"), Path.Combine(directory, "Local"));
        record.Media.Attach(host, fake);
        record.AttachRecorder(new WindowsRecordingDevice(fake, new WindowsReviewService(paths), () => 0));
        record.Media.SetOpen(true);
    }

    // Run without raising a tray window or depending on the active desktop.
    internal static void Controls(Avalonia.Controls.ApplicationLifetimes.IClassicDesktopStyleApplicationLifetime desktop)
    {
        desktop.ShutdownMode = ShutdownMode.OnExplicitShutdown;
        Avalonia.Threading.Dispatcher.UIThread.Post(async () =>
        {
            try
            {
                await Panel(new Window(), Check);
                Console.WriteLine("PASS");
                desktop.Shutdown();
            }
            catch (Exception ex) { Console.Error.WriteLine(ex); desktop.Shutdown(1); }
        });
    }

    internal static async Task Panel(Window host, Action<bool, string> check)
    {
        static void Click(Button b) => b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        static async Task Until(Func<bool> ready)
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            while (!ready()) await Task.Delay(20, timeout.Token);
        }
        var root = Directory.CreateTempSubdirectory("panel-");
        var paths = new WindowsPaths(Path.Combine(root.FullName, "Videos"), Path.Combine(root.FullName, "Local"));
        var service = new WindowsReviewService(paths);
        using var fake = new CaptureFixture();
        long free = 0;
        var recorder = new WindowsRecordingDevice(fake, service, () => free);
        var panel = new PanelView();
        var record = panel.Recording;
        record.Media.Attach(host, fake);
        record.AttachRecorder(recorder);
        panel.AttachReview(service);
        try
        {
            check(!service.CanGenerate, "assistant starts off");
            var profile = new WindowsAssistant("claude", Path.Combine(root.FullName, "profile.exe"), "it");
            Directory.CreateDirectory(paths.Data);
            File.WriteAllText(Path.Combine(paths.Data, "assistant.json"), System.Text.Json.JsonSerializer.Serialize(profile));
            check(WindowsAssistant.Load(paths) == profile, "import the original trusted launcher");
            string file = Path.Combine(paths.Data, "preferences.json");
            var prefs = new Preferences
            {
                Recordings = paths.Recordings, Vault = Path.Combine(root.FullName, "Notes"), Tasks = Path.Combine(root.FullName, "Tasks"),
                Language = profile.Language, Assistant = profile.Provider, Executable = profile.Executable,
                RecorderName = "Test Host", Captions = "English", PanelTextSize = 11, Size = 14, Times = true, Profile = "never serialize",
                Presets = [new("Private demo", "Audio only", true, true, true)]
            };
            prefs.Save(file);
            var saved = Preferences.Load(file);
            check(saved.PanelTextSize == 11 && saved.Size == 14, "panel and caption sizes persisted separately");
            service.Apply(saved);
            check(saved.Presets.Single() == prefs.Presets.Single() && service.Assistant == profile && service.Owner == "Test Host" &&
                !File.ReadAllText(file).Contains("never serialize"), "preferences and presets round trip without a private launcher label");
            prefs.Inbox = "../escape";
            try { prefs.Save(file); throw new Exception("Invalid inbox accepted"); } catch (InvalidDataException) { }
            check(Preferences.Load(file).Inbox == "", "invalid edits preserve saved settings");
            record.Configure(saved);
            SourceTests.Share(record.Media, "Auto draft · Private demo");
            check(record.Media.AudioOnly && record.VoiceConsent.IsVisible && record.ActivePreset?.WriteNote == true &&
                record.CaptionSize == 14 && record.Language.Text == "English", "custom preset and per-call approval");
            Click(record.StartButton);
            check(!record.IsCapturing, "preset cannot consent to recognition");
            saved.Voices = false;
            saved.Size = 12; saved.Captions = "Italian"; saved.Times = false;
            saved.Assistant = saved.Executable = ""; saved.Presets.Clear();
            record.Configure(saved);
            service.Apply(saved);
            check(!service.CanGenerate && record.ActivePreset == null && !record.VoiceConsent.IsVisible, "turn assistant off and delete preset");
            DateTime day = new(2026, 1, 15, 10, 0, 0);
            check(!PanelHost.EveningDue(day.AddHours(8), day) && PanelHost.EveningDue(day.AddHours(9), day) &&
                PanelHost.EveningDue(day.AddDays(1), day) && !PanelHost.EveningDue(day.AddDays(1), day.AddHours(9)),
                "evening schedule catches up once after sleep");
            var watch = new WindowsCallWatch();
            check(!watch.Update([1], 0) && !watch.Update([], 10) && !watch.Update([], 20) &&
                !watch.Update([2], 21) && !watch.Update([2], 41) && !watch.Update([], 42) &&
                !watch.Update([2], 47) && !watch.Update([], 50) && !watch.Update([], 55) &&
                watch.Update([], 56) && !watch.Update([], 57), "ignore brief microphone use and gaps, then report call end once");
            SourceTests.Share(record.Media, "Audio only");
            int alerts = 0;
            record.Attention += () => alerts++;
            Click(record.StartButton);
            check(!record.IsCapturing && !record.StartAnyway.IsVisible && alerts == 1, "reserve protects file finalization");
            free = 9_334_603_776;
            Click(record.StartButton);
            check(!record.IsCapturing && record.StartAnyway.IsVisible && alerts == 2, "warn before opening devices with low space");
            Click(record.StartAnyway);
            check(record.Starting, "explicit low space override");
            Click(record.CancelStart);
            free = 40_000_000_000;
            fake.AllowStart.Set();
            await Until(() => !record.IsCapturing);
            check(!fake.Active && !Directory.Exists(paths.Recordings), "cancel before capture");
            record.Recognize.IsChecked = true;
            Click(record.StartButton);
            check(record.VoiceConsent.IsVisible && !record.IsCapturing, "explicit permission needed for each call");
            Click(record.AllowVoices);
            Click(record.StartButton);
            await Until(() => record.InCall.IsVisible);
            check(fake.Active && fake.Pictures == 0 && fake.Input!.Running && fake.Output!.Running, "start audio without display access");
            free = 10_000_000_000;
            record.CheckRecordingSpace();
            record.CheckRecordingSpace();
            check(alerts == 3 && record.IsCapturing, "warn once if disk space drops mid-call");
            free = 40_000_000_000;
            record.Media.SelectSource(new("screen:2", "Missing"));
            check(record.Media.AudioOnly && !record.Media.Busy, "failed change retains audio only");
            record.Media.SelectSource(new("screen:1", "Test screen"));
            check(!record.Media.AudioOnly && fake.Pictures > 0, "change to selected display");
            var system = fake.Output!;
            record.Media.SelectSource(new("window:2:33:44", "Meeting"));
            await Until(() => !record.Media.Busy);
            var isolated = fake.Output!;
            check(!system.Running && isolated.Running && record.Media.SourceId == "window:2:33:44",
                "switch to window replaces system loopback");
            record.Media.SelectSource(new("app:2:33", "Unavailable application"));
            await Until(() => !record.Media.Busy);
            check(isolated.Running && fake.Output == isolated && record.Media.SourceId == "window:2:33:44",
                "failed isolation keeps the previous window and output");
            record.Media.SelectSource(new("screen:1", "Test screen"));
            await Until(() => !record.Media.Busy);
            check(!isolated.Running && fake.Output!.Running, "explicit display selection restores system loopback");
            var old = fake.Input!;
            recorder.Change("screen:1", "other");
            check(!old.Running && fake.Input!.Running, "live switch releases previous microphone");
            Click(panel.MuteButton);
            var lost = fake.Output!;
            var folder = record.RecordingFolder!;
            lost.StopRecording();
            await Until(() => panel.SessionLabel.Text == "Reconnecting…");
            check(alerts == 4 && !record.Media.IsEnabled && record.StopButton.IsEnabled, "immediate alert while Stop remains available");
            await Until(() => lost.Running && panel.SessionLabel.Text == "Mic off");
            check(lost.Starts == 2 && fake.Output == lost && record.Muted && record.RecordingFolder == folder &&
                File.Exists(Path.Combine(folder, "interruptions.jsonl")), "resume the same device, folder and mute state");
            record.Point.Text = "Demo";
            Click(record.MarkButton);
            record.FinishRecording(false);
            await Until(() => !record.IsCapturing);
            check(!fake.Active && !fake.Input!.Running && !fake.Output!.Running && record.Recognize.IsChecked == false,
                "stop releases devices and resets consent");
            check(panel.Review.Retry.IsVisible && !panel.Review.Offer.IsVisible, "recording survives missing models and offers retry");
            panel.Select(0);
            record.ChooseLanguage("Off");
            Click(record.StartButton);
            await Until(() => record.InCall.IsVisible);
            string discarded = record.RecordingFolder!;
            var discardedInput = fake.Input!;
            discardedInput.StopRecording();
            await Until(() => panel.SessionLabel.Text == "Reconnecting…");
            Click(record.ConfirmDiscard);
            await Until(() => !record.IsCapturing);
            check(Directory.Exists(discarded + ".recycled") && !Directory.Exists(discarded), "discard moves only the selected session");
            Click(record.StartButton);
            await Until(() => record.InCall.IsVisible);
            fake.Output!.Fail = true;
            fake.Output.StopRecording();
            await Until(() => !record.IsCapturing);
            check(discardedInput.Starts == 1, "discard cancels pending recovery");
            check(!fake.Active && record.Reveal.IsVisible && File.Exists(Path.Combine(record.RecordingFolder!, "mic.wav")) &&
                panel.Review.CaptureNotice.IsVisible && panel.Review.Retry.Content as string == "Transcribe",
                "failed resume saves partial session and respects captions off");
            panel.Select(0);
            record.ChooseLanguage("English");
            Click(record.StartButton);
            await Until(() => record.InCall.IsVisible);
            fake.Input!.Fail = true;
            fake.Input.StopRecording();
            await Until(() => !record.IsCapturing);
            check(panel.Review.CaptureNotice.IsVisible && panel.Review.Retry.Content as string == "Retry transcription",
                "recoverable audio triggers automatic transcription, even when models need installing");
        }
        finally { record.Media.Release(); fake.AllowStart.Dispose(); root.Delete(true); }
    }

    static async Task TestModels(WindowsPaths paths, string fixture)
    {
        // Opt-in model integration check. Only synthetic speech supplied by the test runner.
        var models = new WindowsModels(fixture);
        await models.Install();
        await models.Final.Install();
        foreach (var (file, locale) in new[] { ("speech.wav", "en_US"), ("italian.wav", "it_IT") })
        {
            string source = Path.Combine(fixture, file);
            if (file == "italian.wav" && !File.Exists(source)) continue;
            var folder = WindowsMeeting.CreateFolder(paths.Recordings);
            using var input = new WaveFileReader(source);
            var bytes = new byte[input.Length];
            input.ReadExactly(bytes);
            var session = new WindowsMeeting(folder, "audio", locale, true);
            bool active = true;
            var caption = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var reader = Task.Run(() => WindowsSpeech.Read(folder, models, locale, true,
                () => Volatile.Read(ref active), lines => caption.TrySetResult()));
            try
            {
                double end = input.TotalTime.TotalSeconds;
                session.Call.Push(bytes, bytes.Length, end);
                session.Call.Meter(end + 1.5);
                session.Mic.Meter(end + 1.5);
                await Task.WhenAny(reader, caption.Task, Task.Delay(TimeSpan.FromSeconds(30)));
                session.Finish("");
            }
            finally { session.Dispose(); Volatile.Write(ref active, false); }
            var turns = await reader;
            Check(caption.Task.IsCompleted && turns.Any(t => t.Text.Length > 2 && t.Vector?.Length == 256) && turns.All(t => !t.Mic),
                locale + " live and final local speech, embedding, silent microphone");
            var anonymous = WindowsSpeech.Read(folder, models, locale, false);
            Check(anonymous.Length > 0 && anonymous.All(t => t.Vector == null), "consent off skips speaker extraction");
            var words = WindowsFinal.Read(folder, models.Final);
            Check(words.Length >= 3 && words.All(w => !w.Mic && w.End >= w.Start),
                locale + " Parakeet word timing and silent microphone");
            string reference = Path.ChangeExtension(source, ".txt");
            if (File.Exists(reference))
            {
                var (errors, count) = WordErrors(File.ReadAllText(reference), string.Join(" ", words.Select(w => w.Text)));
                Check(count > 0 && errors * 10 <= count, $"{locale} synthetic transcript, {errors} edits for {count} words");
                CheckQuietMicrophone(folder, bytes, models, locale, File.ReadAllText(reference));
            }
            var bridge = new WindowsReviewService(paths);
            var saved = await bridge.Run(new { action = "transcribe", session = Path.GetFileName(folder), words,
                mixedPrecision = models.Final.MixedPrecision, duration = input.TotalTime.TotalSeconds + 1.5, turns = anonymous });
            var text = File.ReadAllText(Path.Combine(folder, "transcript.md"));
            Check(saved.GetProperty("state").GetString() == "ready" && text.Contains("Parakeet v3") && text.Contains("FP32") &&
                text.Contains(words[1].Text) && text.Contains("**Call**"), "final local transcript through Swift");
        }
    }

    static void CheckQuietMicrophone(string folder, byte[] bytes, WindowsModels models, string locale, string reference)
    {
        const int rate = WindowsTrack.Rate;
        var speech = System.Runtime.InteropServices.MemoryMarshal.Cast<byte, short>(bytes);
        float peak = 0;
        foreach (var sample in speech) peak = Math.Max(peak, Math.Abs((int)sample));
        Check(peak > 0, "non-empty reference speech");
        var quiet = new float[speech.Length + 36 * rate];
        var random = new Random(42);
        for (int i = 0; i < quiet.Length; i++)
        {
            int j = i - 18 * rate;
            // Quiet speech between a low hum and stationary microphone hiss.
            quiet[i] = j < 0 ? 0.003f * MathF.Sin(2 * MathF.PI * 60 * i / rate)
                : j < speech.Length ? speech[j] / peak * 0.002f : (random.NextSingle() - 0.5f) * 0.004f;
        }
        var test = Directory.CreateDirectory(Path.Combine(folder, "quiet")).FullName;
        string mic = Path.Combine(test, "mic.wav");
        using (var input = new WaveFileWriter(mic, new WaveFormat(rate, 16, 1)))
            input.WriteSamples(quiet, 0, quiet.Length);
        using (var output = new WaveFileWriter(Path.Combine(test, "call.wav"), new WaveFormat(rate, 16, 1)))
            output.WriteSamples(new float[quiet.Length], 0, quiet.Length);
        var original = File.ReadAllBytes(mic);
        var words = WindowsFinal.Read(test, models.Final);
        var (errors, count) = WordErrors(reference, string.Join(" ", words.Select(w => w.Text)));
        Check(count > 0 && errors * 10 <= count, $"{locale} quiet microphone, {errors} edits for {count} words");
        double end = 18 + speech.Length / (double)rate;
        Check(words.All(w => w.Mic && w.Start >= 17.5 && w.Start <= end + 0.5) &&
            File.ReadAllBytes(mic).SequenceEqual(original), "no words from hum or hiss and original PCM preserved");
    }

    // Measure substitutions, omissions and insertions without printing transcript text.
    static (int Errors, int Count) WordErrors(string reference, string transcript)
    {
        static string[] Tokens(string text) => System.Text.RegularExpressions.Regex
            .Matches(text.Normalize().ToLowerInvariant(), @"[\p{L}\p{N}]+").Select(m => m.Value).ToArray();
        var original = Tokens(reference);
        var decoded = Tokens(transcript);
        int[] row = Enumerable.Range(0, original.Length + 1).ToArray();
        foreach (var word in decoded)
        {
            int previous = row[0]++;
            for (int i = 1; i < row.Length; i++)
            {
                int replace = previous + (word == original[i - 1] ? 0 : 1);
                previous = row[i];
                row[i] = Math.Min(replace, 1 + Math.Min(row[i], row[i - 1]));
            }
        }
        return (row[^1], original.Length);
    }
}
