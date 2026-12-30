using System.Diagnostics;
using System.Text.Json;

namespace Notchscribe.Desktop;

public sealed record TranscriptLine(int Time, string Speaker, string Text)
{
    public string Name => Speaker == "Tu" ? "You" : Speaker;
    public string Timestamp => Time < 3600 ? $"{Time / 60:00}:{Time % 60:00}" : $"{Time / 3600}:{Time / 60 % 60:00}:{Time % 60:00}";
}

internal static class DesktopCore
{
    internal const int Limit = 8 * 1024 * 1024;
    internal static async Task<TranscriptLine[]> ReadTranscriptAsync(Stream input)
    {
        var lines = await RunAsync<TranscriptLine[]>("transcript", input);
        return lines.Length > 0 ? lines : throw new InvalidDataException();
    }

    internal static async Task<T> RunAsync<T>(string command, Stream input, WindowsPaths? paths = null, int timeoutSeconds = 15, string? credential = null) where T : class
    {
        if (input.CanSeek && input.Length > Limit) throw new InvalidDataException();
        var name = OperatingSystem.IsWindows() ? "notchscribe-desktop-core.exe" : "notchscribe-desktop-core";
        var start = new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, name))
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            ArgumentList = { command }
        };
        if (OperatingSystem.IsWindows() && paths == null) start.Environment["NOTCHSCRIBE_DESKTOP_DATA"] = Preferences.Root;
        if (paths != null)
        {
            start.Environment["NOTCHSCRIBE_DESKTOP_DATA"] = paths.Data;
            start.Environment["NOTCHSCRIBE_VOICES"] = Path.Combine(paths.Data, "wespeaker-resnet34", "known.json");
            start.Environment["NOTCHSCRIBE_DESKTOP_RECORDINGS"] = paths.Recordings;
        }
        start.Environment.Remove("NOTCHSCRIBE_DESKTOP_API_KEY");
        if (credential is "notion" or "both")
        {
            if (Credentials.Read("notion") is { Length: > 0 } notion)
                start.Environment["NOTCHSCRIBE_NOTION_TOKEN"] = notion;
        }
        else if (command != "settings") start.Environment.Remove("NOTCHSCRIBE_NOTION_TOKEN");
        if (credential is "api" or "both" && Credentials.Read("api") is { Length: > 0 } api)
            start.Environment["NOTCHSCRIBE_DESKTOP_API_KEY"] = api;
        using var worker = Process.Start(start) ?? throw new InvalidOperationException();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(timeoutSeconds));
        var cancel = timeout.Token;
        try
        {
            var errors = worker.StandardError.BaseStream.CopyToAsync(Stream.Null, cancel);
            var buffer = new byte[65536];
            int total = 0;
            await using (var pipe = worker.StandardInput.BaseStream)
            {
                int n;
                while ((n = await input.ReadAsync(buffer, cancel)) > 0)
                {
                    if ((total += n) > Limit) throw new InvalidDataException();
                    await pipe.WriteAsync(buffer.AsMemory(0, n), cancel);
                }
            }

            var lines = await JsonSerializer.DeserializeAsync<T>(
                worker.StandardOutput.BaseStream, JsonSerializerOptions.Web, cancel);
            await Task.WhenAll(worker.WaitForExitAsync(cancel), errors);
            if (worker.ExitCode != 0 || lines == null) throw new InvalidDataException();
            return lines;
        }
        finally
        {
            if (!worker.HasExited) worker.Kill(entireProcessTree: true);
        }
    }
}
