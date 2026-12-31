using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using Avalonia.Threading;

namespace Notchscribe.Desktop;

internal static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
#if WINDOWS
        // The installer checks this handle before installing or uninstalling.
        // Never ask Windows to terminate a recording or a draft editor.
        using var presence = new Mutex(false, "Notchscribe.Desktop.Preview");
        if (args is ["--test-process-audio"]) { Task.Run(ProcessAudioTests.Run).GetAwaiter().GetResult(); return 0; }
#endif
        if (args is ["--test-windows-recording"] or ["--test-windows-recording", _])
        {
            WindowsRecordingTests.Run(args.ElementAtOrDefault(1)).GetAwaiter().GetResult();
            return 0;
        }
        if (args is ["--test-transcript"]) { ShellTests.Transcript().GetAwaiter().GetResult(); return 0; }
        if (args is ["--test-updates"]) { ShellTests.Updates(); return 0; }
        if (args is ["--test-placement"]) { ShellTests.Placement(); return 0; }
        var builder = AppBuilder.Configure<App>().UsePlatformDetect()
            .With(new Avalonia.Media.FontManagerOptions
            {
                DefaultFamilyName = "avares://Notchscribe.Desktop/fonts/poppins#Poppins"
            });
        if (OperatingSystem.IsMacOS())
            builder.With(new MacOSPlatformOptions { ShowInDock = false });
        if (OperatingSystem.IsWindows())
            builder.With(new Win32PlatformOptions { WinUICompositionBackdropCornerRadius = 10 });
        return builder.StartWithClassicDesktopLifetime(args);
    }
}

public partial class App : Application
{
    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
#if WINDOWS
            if (desktop.Args is ["--test-tone-window"])
            {
                ProcessAudioTests.Fixture(desktop);
                base.OnFrameworkInitializationCompleted();
                return;
            }
#endif
            if (desktop.Args is ["--test-preview", var destination] && OperatingSystem.IsMacOS())
                MonitorTest.Run(desktop, destination);
            else if (desktop.Args is ["--test-record-controls"])
                WindowsRecordingTests.Controls(desktop);
            else if (desktop.Args is ["--render", var directory])
                PreviewExport.Run(desktop, directory);
            else
            {
                desktop.ShutdownMode = ShutdownMode.OnExplicitShutdown;
                Dispatcher.UIThread.Post(() =>
                {
                    void Launch(Preferences? settings)
                    {
                        var host = new PanelHost(desktop, settings);
                        desktop.Exit += (_, _) => host.Dispose();
                        if (this.TryGetFeature<IActivatableLifetime>() is { } lifetime)
                            lifetime.Activated += (_, e) =>
                            {
                                if (e.Kind == ActivationKind.Reopen) host.Open();
                            };
                        if (desktop.Args is ["--test-shell", var log])
                            ShellTests.Run(desktop, host, log);
                        else if (desktop.Args is ["--test-record", var folder] && OperatingSystem.IsMacOS())
                            RecordingTest.Run(desktop, host, folder);
                        else
                            host.Start();
                    }
                    if (desktop.Args is ["--test-shell" or "--test-record", _]) { Launch(null); return; }
                    Preferences settings;
                    try { settings = Preferences.Load(Preferences.FileName); }
                    catch (Exception) { SettingsRecovery.Show(desktop, Launch); return; }
                    Launch(settings);
                });
            }
        }
        base.OnFrameworkInitializationCompleted();
    }
}
