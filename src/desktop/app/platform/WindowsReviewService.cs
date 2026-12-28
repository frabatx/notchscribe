using System.Runtime.InteropServices;
using System.Text.Json;
using Avalonia.Threading;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;

namespace Notchscribe.Desktop;

internal sealed class WindowsReviewService(WindowsPaths paths) : IReviewService
{
    internal WindowsPaths Paths => paths;
    public bool CanGenerate => false;
    public event Action<string, string, string>? Changed;
    readonly Dictionary<string, Task<WindowsSpeech.Turn[]>> live = [];
    readonly SemaphoreSlim bridge = new(1, 1);
    WaveOutEvent? player;
    WaveFileReader? clip;
    int playback;

    internal void Accept(string folder, Task<WindowsSpeech.Turn[]> result) => live.Add(folder, result);

    internal async Task<JsonElement> Run(object request)
    {
        using var data = new MemoryStream(JsonSerializer.SerializeToUtf8Bytes(request, JsonSerializerOptions.Web));
        await bridge.WaitAsync();
        try
        {
            using var result = await DesktopCore.RunAsync<JsonDocument>("windows", data, paths);
            return result.RootElement.Clone();
        }
        finally { bridge.Release(); }
    }

    internal async Task<string> Save(string folder, WindowsSpeech.Turn[] turns)
    {
        using var reader = new WaveFileReader(Path.Combine(folder, "mic.wav"));
        var result = await Run(new
        {
            action = "transcribe", session = Path.GetFileName(folder), duration = reader.TotalTime.TotalSeconds,
            turns = turns.Select(t => new
            {
                t.Start, t.Duration, t.Mic, t.Text,
                vector = t.Vector == null ? null : MemoryMarshal.AsBytes(t.Vector.AsSpan()).ToArray()
            })
        });
        return result.GetProperty("state").GetString()!;
    }

    public async void Send(string action, string folder, string text = "")
    {
        void Emit(string state, string message = "") => Changed?.Invoke(folder, state, message);
        bool people = action.StartsWith("people", StringComparison.Ordinal);
        try
        {
            if (action == "list")
            {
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
            var transcript = Path.Combine(folder, "transcript.md");
            if (File.Exists(transcript))
            {
                Emit(File.ReadLines(transcript).Any(l => l.StartsWith(": ")) ? "ready" : "empty");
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
