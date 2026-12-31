using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.VisualTree;

namespace Notchscribe.Desktop;

internal static class SetupTests
{
    internal static async Task Exercise(Action<bool, string> check)
    {
        static void Click(Button b) => b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        static Button FindButton(SettingsWindow window, string name) =>
            window.GetVisualDescendants().OfType<Button>().Single(b => b.Content is string title && title == name);
        static async Task Idle(SettingsWindow window)
        {
            for (int i = 0; window.Working && i < 250; i++) await Task.Delay(60);
            if (window.Working) throw new TimeoutException("Setup did not settle");
            window.UpdateLayout();
        }
        var root = Directory.CreateTempSubdirectory("guide-");
        try
        {
            var vault = root.CreateSubdirectory("Notes");
            string existing = Path.Combine(vault.CreateSubdirectory("Work").FullName, "00 - Call.base");
            File.WriteAllText(existing, "My own filters");
            string launcher = Path.Combine(root.FullName, "codex.exe");
            File.WriteAllText(launcher, "Never executed");
            check(AssistantDiscovery.Find("codex", [".", "", root.FullName]) == launcher &&
                AssistantDiscovery.Find("claude", [root.FullName]) == "", "Only suggest known local executables");
            if (!OperatingSystem.IsWindows()) File.SetUnixFileMode(launcher, UnixFileMode.UserRead | UnixFileMode.UserExecute);
            int saved = 0;
            SettingsWindow Open()
            {
                var sample = new Preferences { RecorderName = "Sam", Vault = vault.FullName, Tasks = root.FullName,
                    Recordings = root.FullName, Claude = launcher, Profile = "Dedicated profile", ClaudeLauncher = launcher };
                if (OperatingSystem.IsMacOS())
                    sample.Original = new MacMigration(Path.Combine(root.FullName, "Original"), "Off", true,
                        [new("Planning", "Window…", true, false, false)]);
                var main = new ProviderProfile { Name = "Claude Work", Command = launcher };
                sample.Providers.Add(main);
                sample.ChooseProvider(main);
                var window = new SettingsWindow(sample, _ => saved++, _ => { }, () => false)
                { Width = 674, Opacity = 0, ShowActivated = false, ShowInTaskbar = false };
                window.Select(SettingsWindow.Pages.Length);
                window.Show();
                window.UpdateLayout();
                return window;
            }
            var cancel = Open();
            if (OperatingSystem.IsMacOS())
            {
                var before = cancel.Draft.Active;
                var import = FindButton(cancel, "Import recording settings");
                Click(import);
                Click(import);
                check(cancel.Draft.Active == before && cancel.Draft.Presets.Count == 1 && cancel.Draft.Captions == "Off" &&
                    cancel.Draft.StopOnEnd && cancel.Draft.EarlierRecordings == "" && saved == 0,
                    "import is repeatable, pending and independent of archive access");
                var earlier = cancel.GetVisualDescendants().OfType<CheckBox>().Single(
                    box => box.Content is TextBlock title && title.Text!.StartsWith("Show earlier transcripts"));
                earlier.IsChecked = true;
                check(cancel.Draft.EarlierRecordings == cancel.Draft.Original!.Folder && cancel.Draft.Recordings == root.FullName,
                    "linking the archive leaves new recordings separate");
            }
            Click(cancel.Cancel);
            check(!cancel.IsVisible && saved == 0, "Defer setup without committing");
            var editor = Open();
            editor.Select(2);
            var first = editor.Draft.Active!;
            var firstKey = first.Key;
            editor.AddProvider("claude");
            var other = editor.Draft.Providers.Last();
            editor.UpdateLayout();
            var fields = editor.GetVisualDescendants().OfType<TextBox>().Where(x => x.IsEffectivelyVisible).ToArray();
            check(fields.Length == 3 && editor.Draft.Active == first, "Adding a profile leaves the active account alone");
            fields[0].Text = "Personal";
            fields[1].Text = launcher;
            var missing = Path.Combine(root.FullName, "Missing folder");
            fields[2].Text = missing;
            Click(FindButton(editor, "Use for drafts"));
            await Idle(editor);
            check(editor.Draft.Active == first && editor.Message.Text?.Contains("folder") == true, "Missing folder cannot switch accounts");
            var home = root.CreateSubdirectory("Second profile").FullName;
            fields[2].Text = home;
            Click(FindButton(editor, "Use for drafts"));
            await Idle(editor);
            check(editor.Draft.Active == other && editor.Draft.ConfigFolder == home && first.Key == firstKey,
                "Same executable with separate config folders");
            editor.EditProvider(first);
            editor.UpdateLayout();
            check(editor.Draft.Active == other && editor.Scroll.Extent.Width <= editor.Scroll.Viewport.Width + 1,
                "Browsing keeps the selected provider at minimum width");
            var labels = editor.GetVisualDescendants().OfType<TextBlock>()
                .Where(x => x.IsEffectivelyVisible).Select(x => x.Text ?? "").ToArray();
            check(labels.Count(x => x == "Notes & tasks") == 1 &&
                !labels.Any(x => x.StartsWith("Meeting notes and tasks") || x.Contains("CLAUDE_CONFIG_DIR") || x == "Not checked"),
                "Only the provider row identifies the active account while browsing");
            var prefs = Path.Combine(root.FullName, "preferences.json");
            editor.Draft.PrepareProviders();
            editor.Draft.Save(prefs);
            var restored = Preferences.Load(prefs);
            check(restored.Active?.Name == "Personal" && restored.Active.Folder == home &&
                restored.Active.Command == launcher && restored.Providers.Count == 2, "Provider survives reload");
            var env = new Dictionary<string, string?> { ["CODEX_HOME"] = "stale", ["CLAUDE_CONFIG_DIR"] = "stale" };
            restored.Active!.ApplyEnvironment(env);
            check(env["CLAUDE_CONFIG_DIR"] == home && !env.ContainsKey("CODEX_HOME"), "Scope CLI account environment");
            if (OperatingSystem.IsWindows())
            {
                editor.EditProvider(other);
                editor.UpdateLayout();
                Click(FindButton(editor, "Turn off"));
                check(editor.Draft.Active == null && editor.Draft.Assistant == "" && editor.Draft.Providers.Count == 2,
                    "Turn off drafts without removing Windows accounts");
            }
            Click(editor.Cancel);
            var wizard = Open();
            Click(wizard.Next);
            await Idle(wizard);
            check(wizard.CurrentStep == 1 && wizard.GetVisualDescendants().OfType<TextBlock>()
                .Any(t => t.Text?.Contains("00 - Call.base") == true), "Recognize a nested call list");
            Click(wizard.Next);
            Click(wizard.Next);
            await Idle(wizard);
            check(wizard.CurrentStep == 3 && wizard.GetVisualDescendants().OfType<CheckBox>()
                .Where(box => box.IsEffectivelyVisible).All(box => box.IsChecked != true), "Installation requires opt-in");
            Click(wizard.Next);
            await Idle(wizard);
            check(wizard.CurrentStep == 4 && saved == 0, "No automatic test or save");
            Click(FindButton(wizard, "Test on this device"));
            await Idle(wizard);
            check(wizard.GetVisualDescendants().OfType<TextBlock>().Any(t => t.Text?.Contains("Found Orbit") == true),
                "Verify a sample call through the packaged bridge");
            Click(wizard.Save);
            check(!wizard.IsVisible && saved == 1 && File.ReadAllText(existing) == "My own filters" &&
                !File.Exists(Path.Combine(vault.FullName, "Calls.base")), "Finish once without changing existing views");
        }
        finally { root.Delete(true); }
    }
}
