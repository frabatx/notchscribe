using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Media;

namespace Notchscribe.Desktop;

// Recover before constructing any recording or assistant service. In particular,
// a broken profile must never result in a request through a different account.
internal static class SettingsRecovery
{
    internal static void Show(IClassicDesktopStyleApplicationLifetime desktop, Action<Preferences> start)
    {
        var path = Preferences.FileName;
        var message = new TextBlock { TextWrapping = TextWrapping.Wrap, Text =
            "Desktop could not read preferences.json. Restore the previous settings or repair the file, then reopen the app." };
        var restore = new Button { Content = "Restore previous settings", IsEnabled = File.Exists(path + ".previous") };
        if (!restore.IsEnabled) message.Text = "Desktop could not read preferences.json. Check the file and folder permissions, then reopen the app.";
        var folder = new Button { Content = "Settings folder" };
        var quit = new Button { Content = "Quit" };
        var window = new Window
        {
            Title = "Notchscribe Desktop", Width = 430, SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterScreen, CanResize = false,
            Content = new StackPanel { Margin = new Thickness(22), Spacing = 14, Children =
                { message, restore, folder, quit } }
        };
        bool recovered = false;
        window.Closed += (_, _) => { if (!recovered) desktop.Shutdown(); };
        quit.Click += (_, _) => window.Close();
        folder.Click += (_, _) =>
        {
            try { WindowsPaths.Reveal(Preferences.Root); }
            catch { message.Text = Preferences.Root; }
        };
        restore.Click += (_, _) =>
        {
            Preferences previous;
            try { previous = Preferences.RestorePrevious(path); }
            catch { message.Text = "Cannot restore the backup. Check folder access and the previous settings file."; return; }
            recovered = true;
            window.Close();
            start(previous);
        };
        window.Show();
    }
}
