using System.Security.Cryptography;
using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Interactivity;

namespace Notchscribe.Desktop;

internal static partial class ShellTests
{
    static async Task StabilityChecks()
    {
        void Check(bool ok, string description)
        {
            if (!ok) throw new Exception(description);
            Console.WriteLine("OK " + description);
        }

        string hash = Convert.ToHexString(SHA256.HashData("installer"u8));
        var releases = JsonSerializer.SerializeToElement(new[] { "1.2.3", "1.2.2", "1.2.4" }.Select(v => new
        {
            tag_name = "v" + v, draft = v == "1.2.4", prerelease = v == "1.2.3",
            assets = new[] { "mac-arm64.dmg", "win-x64-Setup.exe" }.Select(suffix =>
                new { name = $"Notchscribe-Desktop-{v}-{suffix}", digest = "sha256:" + hash })
        }));
        foreach (bool mac in new[] { true, false })
        {
            var installed = new Version(1, 2, 1, 0);
            Check(DesktopUpdates.SelectUpdate(releases, installed, mac)?.Name.Contains("-1.2.2-") == true &&
                DesktopUpdates.SelectUpdate(releases, new Version(1, 2, 2, 0), mac) == null &&
                DesktopUpdates.SelectUpdate(releases, installed, mac, true)?.Name.Contains("-1.2.3-") == true &&
                DesktopUpdates.SelectUpdate(releases, new Version(1, 2, 3, 0), mac, true) == null,
                $"Stable, beta, draft and downgrade rules · {(mac ? "Mac" : "Windows")}");
        }

        var temp = Directory.CreateTempSubdirectory("desktop-check-");
        try
        {
            string root = temp.FullName, path = Path.Combine(root, "setup.exe");
            async Task Write(string data, CancellationToken token = default)
            {
                using var input = new MemoryStream(System.Text.Encoding.UTF8.GetBytes(data));
                await DesktopUpdates.StoreVerified(input, path, hash, token);
            }
            try { await Write("truncated"); } catch (InvalidOperationException) { }
            try { await Write("installer", new CancellationToken(true)); } catch (OperationCanceledException) { }
            Check(!temp.EnumerateFiles().Any(), "bad and cancelled downloads leave no files");
            await Write("installer");
            await Write("installer");
            Check(File.ReadAllText(path) == "installer", "retry and verified existing file");
            File.WriteAllText(path, "other");
            try { await Write("installer"); throw new Exception("Conflict not reported"); }
            catch (InvalidOperationException) { }
            Check(File.ReadAllText(path) == "other", "download cannot overwrite another file");

            path = Path.Combine(root, "preferences.json");
            var user = new Preferences { Tasks = root, Vault = root, Recordings = root, PanelTextSize = 11 };
            var profile = new ProviderProfile { Name = "Work", Command = Environment.ProcessPath!, Kind = "claude", ConfigFolder = root };
            user.Providers.Add(profile);
            user.ChooseProvider(profile);
            var prior = JsonSerializer.SerializeToNode(user, JsonSerializerOptions.Web)!.AsObject();
            prior.Remove("includeBeta");
            prior.Remove("earlierRecordings");
            File.WriteAllText(path, prior.ToJsonString());
            var upgraded = Preferences.Load(path);
            Check(!upgraded.IncludeBeta && upgraded.PanelTextSize == 11 && upgraded.Active?.Name == "Work" &&
                upgraded.ConfigFolder == root && upgraded.Executable == user.Executable, "previous preferences retain pinned provider and opt into stable only");
            upgraded.IncludeBeta = true;
            upgraded.Save(path);
            Check(Preferences.Load(path).IncludeBeta && !Preferences.Load(path + ".previous").IncludeBeta, "channel saved with prior settings retained");
            upgraded.PanelTextSize = 13;
            upgraded.Save(path);
            File.WriteAllText(path, "{");
            try { upgraded.Save(path); throw new Exception("Unreadable settings overwritten"); } catch (JsonException) { }
            var restored = Preferences.RestorePrevious(path);
            Check(restored.PanelTextSize == 11 && restored.IncludeBeta && restored.DraftProfile == profile.Id &&
                File.ReadAllText(temp.GetFiles("*.unreadable-*").Single().FullName) == "{", "corrupt preferences preserved and previous profile restored");

            var original = MacMigration.Read(new()
            {
                ["macRecordings"] = root, ["macCaptions"] = "en_US", ["macStop"] = "true",
                ["macPresets"] = """[{"name":"Audio only","source":"audio","headphones":"true"},{"name":"Focus","source":"window","headphones":"true"},{"name":"focus","source":"display","headphones":"false"}]"""
            })!;
            Check(original.Import(user) == 1 && original.Import(user) == 0 &&
                user.Presets.Single() == new RecordingPreset("Focus", "Window…", true, false, false) &&
                user.Captions == "English" && user.StopOnEnd && user.Active?.Id == profile.Id,
                "original custom presets import once without consent or provider changes");
            var meeting = temp.CreateSubdirectory("2026-01-03 08-10-00");
            File.WriteAllText(Path.Combine(meeting.FullName, "meeting.json"), "{}");
            var transcript = Path.Combine(meeting.FullName, "transcript.md");
            File.WriteAllText(transcript, "Sample");
            var partial = temp.CreateSubdirectory("partial");
            File.WriteAllText(Path.Combine(partial.FullName, "meeting.json"), "{}");
            if (!OperatingSystem.IsWindows())
            {
                File.CreateSymbolicLink(Path.Combine(partial.FullName, "transcript.md"), transcript);
                Directory.CreateSymbolicLink(Path.Combine(root, "alias"), meeting.FullName);
            }
            Check(MacMigration.Transcripts(root).Single().FullName == meeting.FullName &&
                File.ReadAllText(transcript) == "Sample", "read-only archive skips incomplete and linked recordings");
        }
        finally { temp.Delete(true); }
    }

    static async Task TestDraftRecovery(Action<bool, string> check)
    {
        var temp = Directory.CreateTempSubdirectory("draft-test-");
        try
        {
            ReviewView Reopen(SampleReview service, string source)
            {
                var view = new ReviewView();
                view.EnableRecovery(temp.FullName);
                view.Attach(service);
                view.AddMeeting("fixture", false);
                service.EmitState("fixture", "draft", source);
                return view;
            }
            var first = Reopen(new(), "# Original");
            first.Editor.Text = "# Local changes";
            first.NoteTitle.Text = "Updated title";
            first.NotePath.Text = "Work";
            first.AddAction.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await Task.Delay(750);
            check(temp.GetFiles().Length == 1, "autosave draft without publishing");
            var service = new SampleReview();
            var next = Reopen(service, "# Original");
            check(next.NoteTitle.Text == "Updated title" && next.NotePath.Text == "Work" &&
                next.Editor.Text == "# Local changes" && next.TaskCount.Text == "No tasks selected" &&
                service.SaveRequests == 0, "restart restores draft edits without approving any tasks");
            var other = Reopen(new(), "# Replacement");
            check(other.Editor.Text == "# Replacement" && other.NoteTitle.Text == "New", "a new draft never inherits stale edits");
            next.Approve.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            check(service.Saved?.Title == "Updated title" && service.Saved.Actions == null && !temp.GetFiles().Any(),
                "approval removes the recovery file");
            first.FlushEdits();
            other.FlushEdits();
            next.FlushEdits();

            var notion = Reopen(new() { Database = "one" }, "# Cloud");
            notion.Editor.Text = "# Local cloud edits";
            check(notion.FlushEdits(), "save local edits for a Notion destination");
            var moved = Reopen(new() { Database = "two" }, "# Cloud");
            check(!moved.Approve.IsEnabled && moved.Editor.Text == "# Local cloud edits" &&
                moved.Reason.Text!.Contains("destination changed"), "same name does not authorize a different Notion database");
            moved.NoteTitle.Text = "Updated after move";
            moved.FlushEdits();
            var back = Reopen(new() { Database = "one" }, "# Cloud");
            check(back.NoteTitle.Text == "Updated after move" && back.Approve.IsEnabled,
                "destination mismatch preserves the original route across restarts");
            back.FlushEdits();
            var unavailable = Reopen(new() { Offline = true }, "# Offline");
            unavailable.Editor.Text = "# Local while offline";
            unavailable.NoteTitle.Text = "Keep this";
            check(unavailable.FlushEdits(), "unreachable destination still allows a checkpoint");
            var online = Reopen(new(), "# Offline");
            check(!online.Approve.IsEnabled && online.Editor.Text == "# Local while offline" &&
                online.NoteTitle.Text == "Keep this", "offline edits need a destination before saving");
            online.FlushEdits();
        }
        finally { temp.Delete(true); }
    }
}
