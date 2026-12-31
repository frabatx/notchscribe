using System.Text.Json;
using Avalonia.Controls;

namespace Notchscribe.Desktop;

// Keep the two recording roots independent. An archive entry never enters the
// editable review queue, transcription, people identification or task checks.
internal sealed record MacMigration(string Folder, string Captions, bool Stop, RecordingPreset[] Presets)
{
    internal static MacMigration? Read(Dictionary<string, string> values)
    {
        if (!values.TryGetValue("macRecordings", out var path) || !ProviderProfile.Local(path)) return null;
        var presets = new List<RecordingPreset>();
        using var items = JsonDocument.Parse(values["macPresets"]);
        foreach (var item in items.RootElement.EnumerateArray())
        {
            var name = item.GetProperty("name").GetString()?.Trim();
            var source = item.GetProperty("source").GetString() switch
            {
                "display" => "Full screen", "app" => "Application…", "window" => "Window…",
                "audio" => "Audio only", "teams" => "Teams call", _ => null
            };
            if (source == null || string.IsNullOrEmpty(name) || name.Any(char.IsControl) ||
                Preferences.BuiltInPresets.Contains(name, StringComparer.OrdinalIgnoreCase)) continue;
            presets.Add(new(name, source, item.GetProperty("headphones").GetString() == "true", false, false));
        }
        var captions = values["macCaptions"] switch { "en_US" => "English", "it_IT" => "Italian", _ => "Off" };
        return new(path, captions, values["macStop"] == "true", presets.ToArray());
    }

    internal int Import(Preferences settings)
    {
        settings.StopOnEnd = Stop;
        settings.Captions = Captions;
        var names = settings.Presets.Select(x => x.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);
        int before = settings.Presets.Count;
        settings.Presets.AddRange(Presets.Where(item => names.Add(item.Name)));
        return settings.Presets.Count - before;
    }

    internal static bool Readable(DirectoryInfo folder) =>
        folder.Exists && folder.LinkTarget == null && !folder.Name.StartsWith('.') &&
        new FileInfo(Path.Combine(folder.FullName, "meeting.json")) is { Exists: true, LinkTarget: null } &&
        new FileInfo(Path.Combine(folder.FullName, "transcript.md")) is { Exists: true, LinkTarget: null, Length: > 0 };

    internal static DirectoryInfo[] Transcripts(string path)
    {
        var root = new DirectoryInfo(path);
        if (!root.Exists || root.LinkTarget != null) throw new IOException();
        return root.EnumerateDirectories().Where(Readable).OrderByDescending(d => d.Name, StringComparer.Ordinal).ToArray();
    }
}

public partial class ReviewView
{
    string archiveRoot = "";

    internal void LinkArchive(string path)
    {
        archiveRoot = path;
        Earlier.IsVisible = OperatingSystem.IsMacOS() && path.Length > 0;
    }

    async void BrowseEarlier()
    {
        var root = archiveRoot;
        Earlier.IsEnabled = false;
        try
        {
            var calls = await Task.Run(() => MacMigration.Transcripts(root));
            if (root != archiveRoot || !Earlier.IsEffectivelyVisible) return;
            if (calls.Length == 0) { Notification?.Invoke("No completed transcripts in the original folder."); return; }
            var menu = new MenuFlyout();
            foreach (var call in calls)
            {
                Choices.Add(menu, Label(call.FullName), () =>
                {
                    if (root == archiveRoot && MacMigration.Readable(new DirectoryInfo(call.FullName)))
                        OpenTranscript?.Invoke(Path.Combine(call.FullName, "transcript.md"));
                    else Notification?.Invoke("Earlier transcript unavailable.");
                });
            }
            menu.ShowAt(Earlier);
        }
        catch (Exception) { Notification?.Invoke("Cannot open earlier recordings. Check folder access."); }
        finally { Earlier.IsEnabled = true; }
    }
}
