using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Interactivity;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using System.Runtime.InteropServices;

namespace Notchscribe.Desktop;

internal static class MonitorTest
{
    [DllImport("StudioMenu")] static extern int studio_fixture(int action);
    internal static void Run(IClassicDesktopStyleApplicationLifetime desktop, string folder)
    {
        Directory.CreateDirectory(folder);
        var panel = new PanelView { Width = Anchor.Width, Height = 600 };
        var media = panel.Recording.Media;
        var host = new Window
        {
            Width = Anchor.Width,
            Height = 760,
            Opacity = 0,
            ShowActivated = false,
            ShowInTaskbar = false,
            WindowDecorations = WindowDecorations.None,
            Content = panel
        };
        desktop.MainWindow = host;
        void Log(string message) { Console.WriteLine(message); File.AppendAllText(Path.Combine(folder, "test.log"), message + "\n"); }
        void Click(Button b) => b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        async Task WaitFrame(int previous)
        {
            for (int i = 0; i < 70 && (!media.HasFrame || media.FrameCount <= previous); i++) await Task.Delay(100);
            if (!media.HasFrame || media.FrameCount <= previous) throw new Exception("No new frame. " + media.Status.Text);
            Log("Frame received from the demo window.");
        }
        async Task Save(string name)
        {
            await Task.Delay(250);
            panel.Height = Math.Ceiling(panel.Bounds.Height - panel.Viewport.Bounds.Height + panel.Body.Bounds.Height);
            await Task.Delay(240);
            host.UpdateLayout();
            if (!media.HasFrame || Math.Abs(panel.Viewport.Bounds.Height - panel.Body.Bounds.Height) > 1) throw new Exception("Frame or layout missing");
            using var image = new RenderTargetBitmap(new PixelSize((int)panel.Width * 2, (int)panel.Height * 2), new Vector(192, 192));
            image.Render(panel); image.Save(Path.Combine(folder, name + ".png"), PngBitmapEncoderOptions.Default);
            Log(name + " " + panel.Bounds.Size);
        }
        host.Opened += async (_, _) =>
        {
            int result = 0;
            try
            {
                panel.Recording.Freeze();
                Application.Current!.RequestedThemeVariant = ThemeVariant.Dark;
                // Probe device enumeration separately. Keep this view closed, so it cannot start a preview.
                var closed = new MediaView();
                closed.Attach(host, new MacDevice());
                await Task.Delay(300);
                if (!closed.HasDevices || closed.HasFrame) throw new Exception("Device enumeration or visibility gate failed");
                Log(closed.CanRecord ? "Main screen available for automatic preview." : "Screen selection requires the macOS picker.");
                closed.Release();
                Log("Found displays and microphone choices without starting capture.");
                int id = studio_fixture(1);
                await Task.Delay(330);
                if (id <= 0) throw new Exception("No test window");
                media.UseFixture(host, new MacDevice(), id);
                await WaitFrame(0);
                int count = media.FrameCount;
                studio_fixture(2);
                await WaitFrame(count);
                await Save("setup");
                Click(panel.Recording.StartButton);
                await Save("live");
                if (media.PreviewBox.Bounds.Height != 252) throw new Exception("Unexpected live preview height");
                Click(media.Collapse);
                await Task.Delay(350);
                if (media.HasFrame) throw new Exception("Frame retained after closing");
                Log("OK hidden source released");
                Click(media.Collapse);
                await WaitFrame(count);
                if (media.PreviewBox.Bounds.Height != 252) throw new Exception("Preview height changed after reopening");
                Application.Current!.RequestedThemeVariant = ThemeVariant.Light;
                await Save("live-light");
                Click(panel.Recording.StopButton);
                if (media.HasFrame) throw new Exception("Frame retained in draft");
                Log("PASS");
            }
            catch (Exception e) { Log(e.ToString()); result = 1; }
            finally { media.Release(); studio_fixture(0); desktop.Shutdown(result); }
        };
    }
}
