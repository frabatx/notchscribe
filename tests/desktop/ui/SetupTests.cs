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
            int saved = 0;
            SettingsWindow Open()
            {
                var sample = new Preferences { RecorderName = "Sam", Vault = vault.FullName, Tasks = root.FullName,
                    Recordings = root.FullName, Claude = launcher, Profile = "Dedicated profile", ClaudeLauncher = launcher };
                var window = new SettingsWindow(sample, _ => saved++, _ => { }, () => false)
                { Width = 674, Opacity = 0, ShowActivated = false, ShowInTaskbar = false };
                window.Select(SettingsWindow.Pages.Length);
                window.Show();
                window.UpdateLayout();
                return window;
            }
            var cancel = Open();
            Click(cancel.Cancel);
            check(!cancel.IsVisible && saved == 0, "Defer setup without committing");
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
