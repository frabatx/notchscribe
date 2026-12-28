using System.Text.Json;
using NAudio.Wave;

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
            if (fixture != null) await TestModels(paths, fixture);
            Console.WriteLine("PASS");
        }
        finally { root.Delete(true); }
    }

    static async Task TestModels(WindowsPaths paths, string fixture)
    {
        // Opt-in model integration check. Only synthetic speech supplied by the test runner.
        var models = new WindowsModels(fixture);
        await models.Install();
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
            Console.WriteLine(string.Join(" ", turns.Select(t => t.Text)));
            var anonymous = WindowsSpeech.Read(folder, models, locale, false);
            Check(anonymous.Length > 0 && anonymous.All(t => t.Vector == null), "consent off skips speaker extraction");
        }
    }
}
