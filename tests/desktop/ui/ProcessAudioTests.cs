#if WINDOWS
using System.Diagnostics;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;

namespace Notchscribe.Desktop;

// Only run on explicit request. Capture the child we create, never the default
// loopback device or microphone. The two processes emit different quiet tones.
internal static class ProcessAudioTests
{
    [System.Runtime.InteropServices.DllImport("winmm.dll")]
    static extern uint waveOutGetNumDevs();

    static WaveOutEvent Tone(int frequency)
    {
        var player = new WaveOutEvent();
        var signal = new SignalGenerator(48000, 1)
            { Frequency = frequency, Gain = 0.05, Type = SignalGeneratorType.Sin };
        player.Init(signal.ToWaveProvider16());
        player.Play();
        return player;
    }

    internal static void Fixture(IClassicDesktopStyleApplicationLifetime desktop)
    {
        var window = new Window { Title = "Loopback fixture", Width = 350, Height = 200 };
        desktop.MainWindow = window;
        var tone = waveOutGetNumDevs() > 0 ? Tone(500) : null;
        window.Closed += (_, _) => tone?.Dispose();
        Avalonia.Threading.DispatcherTimer.RunOnce(window.Close, TimeSpan.FromSeconds(25));
    }

    internal static async Task Run()
    {
        using var child = Process.Start(new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, "Notchscribe.Desktop.exe"))
        {
            ArgumentList = { "--test-tone-window" }, UseShellExecute = false
        }) ?? throw new InvalidOperationException();
        try
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(12));
            WindowsTarget? target = null;
            while (target == null)
            {
                await Task.Delay(200, timeout.Token);
                if (child.HasExited) throw new InvalidOperationException("Fixture exited");
                target = WindowsTarget.List().Where(d => d.Kind == "window").Select(d => WindowsTarget.Parse(d.id))
                    .FirstOrDefault(t => t?.Pid == child.Id && t.Value.Started == child.StartTime.ToUniversalTime().Ticks);
            }
            using var capture = await WindowsProcessAudio.Open(target.Value);
            using var interference = waveOutGetNumDevs() > 0 ? Tone(900) : null;
            var samples = new List<short>();
            capture.DataAvailable += (_, e) =>
            {
                for (int i = 0; i < e.BytesRecorded; i += 2) samples.Add(BitConverter.ToInt16(e.Buffer, i));
            };
            Exception? error = null;
            capture.RecordingStopped += (_, e) => error = e.Exception;
            capture.StartRecording();
            await Task.Delay(1600);
            capture.StopRecording();
            if (error != null) throw error;
            Console.WriteLine("OK activated WASAPI loopback for the fixture process");
            if (interference == null)
            {
                Console.WriteLine("SKIP two-tone isolation check, no output endpoint");
                return;
            }
            double Amplitude(int frequency)
            {
                double x = 0, y = 0;
                for (int i = 0; i < samples.Count; i++)
                {
                    var phase = 2 * Math.PI * frequency * i / WindowsTrack.Rate;
                    x += samples[i] * Math.Cos(phase);
                    y += samples[i] * Math.Sin(phase);
                }
                return Math.Sqrt(x * x + y * y) / Math.Max(1, samples.Count);
            }
            double selected = Amplitude(500), other = Amplitude(900);
            if (selected < 10 || selected < 10 * other) throw new InvalidDataException("Failed process audio isolation");
            Console.WriteLine("OK selected process audible, unrelated process excluded");
        }
        finally
        {
            if (!child.HasExited) child.Kill();
            await child.WaitForExitAsync();
        }
    }
}
#endif
