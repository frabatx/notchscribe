using System.Text.Json;

namespace Notchscribe.Desktop;

internal static class LocalState
{
    // Stage on the same volume. A failure before replacement leaves the current file intact.
    internal static void Write<T>(string path, T value, string? backup = null)
    {
        byte[] bytes = JsonSerializer.SerializeToUtf8Bytes(value, JsonSerializerOptions.Web);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        string temporary = path + "." + Guid.NewGuid().ToString("N");
        try
        {
            var options = new FileStreamOptions { Mode = FileMode.CreateNew, Access = FileAccess.Write, Share = FileShare.None };
            if (!OperatingSystem.IsWindows()) options.UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite;
            using (var output = new FileStream(temporary, options))
            {
                output.Write(bytes);
                output.Flush(flushToDisk: true);
            }
            if (backup != null && File.Exists(path)) File.Replace(temporary, path, backup);
            else File.Move(temporary, path, overwrite: backup == null);
        }
        finally { File.Delete(temporary); }
    }
}
