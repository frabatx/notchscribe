using System.Runtime.InteropServices;
using System.Text.Json;
using Avalonia.Threading;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;

namespace Notchscribe.Desktop;

internal sealed class WindowsReviewService(WindowsPaths paths) : IReviewService
{
    internal string Owner { get; set; } = "You";
    internal WindowsPaths Paths => paths;
    internal void Apply(Preferences p)
    {
        paths = paths with { Recordings = p.Recordings };
        Owner = string.IsNullOrWhiteSpace(p.RecorderName) ? "You" : p.RecorderName;
        Assistant = new(p.Assistant, p.Executable, p.Language, p.ConfigFolder, p.ProviderName);
        Changed?.Invoke("", "provider", Assistant.Title);
    }
    internal WindowsAssistant Assistant { get; private set; } = WindowsAssistant.Load(paths);
    public bool SupportsOfflineRetry => true;
    public bool CanGenerate => Assistant.Title != "";

    public event Action<string, string, string>? Changed;
    readonly Dictionary<string, Task<WindowsSpeech.Turn[]>> live = [];
    readonly SemaphoreSlim bridge = new(1, 1);
    WaveOutEvent? player;
    WaveFileReader? clip;
    int playback;

    internal void Accept(string folder, Task<WindowsSpeech.Turn[]> result) => live.Add(folder, result);

    internal async Task<JsonElement> Run(object request, int timeout = 15, string? credential = null)
    {
        using var data = new MemoryStream(JsonSerializer.SerializeToUtf8Bytes(request, JsonSerializerOptions.Web));
        await bridge.WaitAsync();
        try
        {
            using var result = await DesktopCore.RunAsync<JsonDocument>("windows", data, paths, timeout, credential);
            return result.RootElement.Clone();
        }
        finally { bridge.Release(); }
    }

    internal async Task<string> Save(string folder, WindowsSpeech.Turn[] turns)
    {
        var final = paths.Models.InstalledFinal;
        var words = final == null ? null : await Task.Run(() => WindowsFinal.Read(folder, final));
        WindowsScreen.Scan screen = new([]);
#if WINDOWS
        if (turns.Any(t => !t.Mic)) screen = await Task.Run(() => WindowsScreen.Read(folder));
#endif
        using var reader = new WaveFileReader(Path.Combine(folder, "mic.wav"));
        var result = await Run(new
        {
            action = "transcribe", words, screen, mixedPrecision = final?.MixedPrecision,
            session = Path.GetFileName(folder), duration = reader.TotalTime.TotalSeconds,
            turns = turns.Select(t => new
            {
                t.Start, t.Duration, t.Mic, t.Text,
                vector = t.Vector == null ? null : MemoryMarshal.AsBytes(t.Vector.AsSpan()).ToArray()
            })
        });
        return result.GetProperty("state").GetString()!;
    }

    internal Task<JsonElement> Review(string action, string folder, string text = "")
    {
        bool notion = action is "routes" or "approve" or "plan" or "suggest" &&
            JsonSerializer.Deserialize<ReviewView.Choice>(text, JsonSerializerOptions.Web)?.Mode == "notion";
        bool api = Assistant.Provider == "api" && action is "draft" or "tasks" or "quickTask" or "checkTasks" or "suggest";
        string? credential = notion ? (api ? "both" : "notion") : api ? "api" : null;
        return Run(new { action, session = Path.GetFileName(folder), text, Assistant.Provider, Assistant.Executable, Assistant.Language, Assistant.ConfigFolder },
            1260, credential);
    }

    static void RevealNote(string folder)
    {
        var path = Path.Combine(folder, "note.md");
        var receipt = Path.Combine(folder, "desktop-note.json");
        if (File.Exists(receipt))
        {
            using var json = JsonDocument.Parse(File.ReadAllBytes(receipt));
            path = json.RootElement.GetProperty("location").GetString()!;
        }
        if (Path.IsPathFullyQualified(path) && path.EndsWith(".md", StringComparison.OrdinalIgnoreCase) && File.Exists(path))
            WindowsPaths.Reveal(Path.GetDirectoryName(path)!);
        else if (Uri.TryCreate(path, UriKind.Absolute, out var url) && url.Scheme == "https" &&
                 url.Host is "notion.so" or "www.notion.so")
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(url.AbsoluteUri) { UseShellExecute = true });
    }

    public async void Send(string action, string folder, string text = "")
    {
        void Emit(string state, string message = "") => Changed?.Invoke(folder, state, message);
        bool people = action.StartsWith("people", StringComparison.Ordinal);
        try
        {
            if (action == "list")
            {
                Emit("provider", Assistant.Title);
                if (!Directory.Exists(paths.Recordings)) return;
                foreach (var dir in Directory.EnumerateDirectories(paths.Recordings).OrderDescending().Take(100))
                    if (File.Exists(Path.Combine(dir, "meeting.json")) && File.Exists(Path.Combine(dir, "mic.wav")) &&
                        !File.GetAttributes(dir).HasFlag(FileAttributes.ReparsePoint))
                        Changed?.Invoke(dir, "meeting", "");
                return;
            }
            if (people)
            {
                int token = ++playback;
                StopClip();
                if (action == "peopleStop") { Emit("clipEnded"); return; }
                var args = JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(text)!;
                args["action"] = JsonSerializer.SerializeToElement(action);
                args["session"] = JsonSerializer.SerializeToElement(Path.GetFileName(folder));
                var response = await Run(args);
                if (action == "peoplePlay")
                {
                    if (token != playback) return;
                    Play(response, () => { if (token == playback) { StopClip(); Emit("clipEnded"); } });
                    Emit("clipPlaying", args["id"].GetString()!);
                }
                else Emit("people", response.GetRawText());
                return;
            }
            if (action == "reveal") { WindowsPaths.Reveal(folder); return; }
            if (action == "revealNote") { RevealNote(folder); return; }
            var transcript = Path.Combine(folder, "transcript.md");
            if (action is not ("transcribe" or "load") || File.Exists(transcript) ||
                File.Exists(Path.Combine(folder, "desktop-note.json")) || File.Exists(Path.Combine(folder, "nota-bozza.json")))
            {
                var response = await Review(action == "transcribe" ? "load" : action, folder, text);
                Emit(response.GetProperty("state").GetString()!, response.GetProperty("message").GetString()!);
                return;
            }
            using var info = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(folder, "meeting.json")));
            var locale = info.RootElement.GetProperty("locale").GetString()!;
            bool recognize = info.RootElement.GetProperty("voiceLibrary").GetBoolean();
            if (action == "load" || (locale == "off" && text != "manual")) { Emit("waiting"); return; }
            if (!paths.Models.Installed)
            {
                Emit("transcriptFailed", "Audio saved. Download the speech models in Record, then retry here.");
                return;
            }
            WindowsSpeech.Turn[] turns;
            if (live.Remove(folder, out var job)) turns = await job;
            else turns = await Task.Run(() => WindowsSpeech.Read(folder, paths.Models, locale, recognize));
            Emit(await Save(folder, turns));
        }
        catch
        {
            if (people)
            {
                StopClip();
                Emit("peopleFailed", "Cannot complete the voice action. Check the name, recording and local library.");
            }
            else if (action is "quickTask" or "checkTasks") Emit("taskFailed", "Assistant unavailable. Edit the task manually.");
            else if (action is "routes" or "plan" or "suggest" or "tasks") Emit("routeFailed", "Cannot complete the request. Your edits are still here.");
            else if (action == "approve") Emit("saveFailed", "Check the destination before retrying. Your edits are still here.");
            else if (action == "draft") Emit("draftFailed", "Check your assistant and local file permissions.");
            else if (action is "revealNote" or "reveal") return;
            else Emit("transcriptFailed", "Cannot read or transcribe this recording. Check its files and speech models.");
        }
    }

    void Play(JsonElement data, Action ended)
    {
        var file = Path.Combine(paths.Recordings, data.GetProperty("session").GetString()!, "call.wav");
        clip = new WaveFileReader(file);
        clip.CurrentTime = TimeSpan.FromSeconds(data.GetProperty("start").GetDouble());
        var slice = new OffsetSampleProvider(clip.ToSampleProvider())
            { Take = TimeSpan.FromSeconds(Math.Clamp(data.GetProperty("length").GetDouble(), 0.1, 10)) };
        player = new WaveOutEvent();
        player.PlaybackStopped += (_, _) => Dispatcher.UIThread.Post(ended);
        player.Init(slice);
        player.Play();
    }

    void StopClip()
    {
        player?.Dispose(); player = null;
        clip?.Dispose(); clip = null;
    }
}
