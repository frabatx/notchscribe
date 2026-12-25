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
        if (input.CanSeek && input.Length > Limit) throw new InvalidDataException();
        var name = OperatingSystem.IsWindows() ? "notchscribe-desktop-core.exe" : "notchscribe-desktop-core";
        var start = new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, name))
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            ArgumentList = { "transcript" }
        };
        using var worker = Process.Start(start) ?? throw new InvalidOperationException();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(15));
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

            var lines = await JsonSerializer.DeserializeAsync<TranscriptLine[]>(
                worker.StandardOutput.BaseStream, JsonSerializerOptions.Web, cancel);
            await Task.WhenAll(worker.WaitForExitAsync(cancel), errors);
            if (worker.ExitCode != 0 || lines is not { Length: > 0 }) throw new InvalidDataException();
            return lines;
        }
        finally
        {
            if (!worker.HasExited) worker.Kill();
        }
    }
}
