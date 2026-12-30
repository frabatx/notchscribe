using Avalonia.Controls;
using Avalonia.Interactivity;

namespace Notchscribe.Desktop;

// Keep the preview's choice separate from the installed app and its presets.
// A missing or unreadable preference must not widen a previous selection.
internal sealed class SourceHistory(string file)
{
    internal static SourceHistory Local() => new(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Notchscribe Desktop", "last-source"));

    internal string? Read()
    {
        try { return File.ReadAllText(file); }
        catch (FileNotFoundException) { return null; }
        catch (DirectoryNotFoundException) { return null; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return ""; }
    }

    internal void Remember(Device source)
    {
        if (source.Kind is not ("screen" or "app" or "window" or "audio")) return;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            File.WriteAllText(file, source.Identity);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { /* Session only. */ }
    }
}

public partial class MediaView
{
    static readonly Device Audio = new("audio", "Audio only");
    static readonly Device Missing = new("missing", "Choose another source…");
    SourceHistory? history;
    Device[] sources = [];
    string? preferred, lastDisplay;
    (Device Source, Device Mic)? pending;
    bool live;
    internal event Action<string, string>? ChangeRequested;
    internal bool CanRecord => ready && source.id is not ("missing" or "screen:") && !source.needsPicker;
    internal string PresetLabel => source.Kind switch
    {
        "audio" => "Audio only", "app" => "Application", "window" or "self" => "Window",
        "screen" => "Full screen", _ => "Choose source…"
    };

    internal void Preset(string preset, Action? selected = null)
    {
        switch (preset)
        {
            case "Audio only": SelectSource(Audio); selected?.Invoke(); break;
            case "Application…": Pick("app", selected); break;
            case "Window…":
            case "Teams call": Pick("window", selected); break;
            default: EntireScreen(selected); break;
        }
    }

    void ShareDisplay(object? sender, RoutedEventArgs e) => EntireScreen();
    void ShareApplication(object? sender, RoutedEventArgs e) => Pick("app");
    void ShareSingleWindow(object? sender, RoutedEventArgs e) => Pick("window");

    void EntireScreen() => EntireScreen(null);
    void EntireScreen(Action? selected)
    {
        var display = screens.FirstOrDefault(d => d.id == lastDisplay) ?? screens.FirstOrDefault();
        if (display != null) SelectSource(display);
        else if (native != null && OperatingSystem.IsMacOS()) { Pick("screen", selected); return; }
        else SelectSource(new("screen:", "Main screen"));
        selected?.Invoke();
    }

    void SourceMenu(object? sender, RoutedEventArgs e)
    {
        if (Busy || (recording && !live)) return;
        var options = new List<(string, Action)>();
        if (OperatingSystem.IsMacOS() || WindowsTarget.Supported)
        {
            options.Add(("Share entire screen", EntireScreen));
            options.Add(("Share application…", () => Pick("app")));
            options.Add(("Share window…", () => Pick("window")));
        }
        options.AddRange(sources.Where(d => !d.needsPicker && (!OperatingSystem.IsWindows() || d.Kind == "screen"))
            .Select(d => (d.label, (Action)(() => SelectSource(d)))));
        options.Add(("Audio only", () => SelectSource(Audio)));
        Choices.Show(sender as Button ?? SourceButton, options);
    }

    void UpdateDevices(Device[] list)
    {
        screens = list.Where(d => d.Kind == "screen").ToArray();
        sources = list.Where(d => d.Kind is "screen" or "window" or "app").ToArray();
        mics = list.Where(d => d.Kind == "mic").ToArray();
        if (!recording && !choosing && !source.id.StartsWith("grant:"))
        {
            if (!ready) preferred = history?.Read();
            source = preferred switch
            {
                null => screens.FirstOrDefault() ?? Missing,
                "audio" => Audio,
                _ => sources.FirstOrDefault(d => d.Identity == preferred) ?? Missing
            };
            if (source.Kind == "screen") lastDisplay = source.Identity;
        }
        if (!recording && !choosing)
            mic = mics.FirstOrDefault(d => d.id == mic.id) ?? new(mic.id, "Microphone unavailable");
        ready = true;
        RefreshText();
        Changed?.Invoke();
        if (!choosing && !recording) Restart();
    }

    // Only the recorder can confirm a live change. Until then, the current label,
    // microphone and remembered selection describe what is actually being saved.
    internal void SelectSource(Device next)
    {
        if (next.needsPicker) { Pick("screen"); return; }
        Choose(next, mic);
    }

    void Choose(Device next, Device microphone)
    {
        if (Busy || (recording && !live)) return;
        StopTest();
        if (recording)
        {
            pending = (next, microphone);
            Controls();
            ChangeRequested?.Invoke(next.id, microphone.id[4..]);
            return;
        }
        Apply(next, microphone);
    }

    void Apply(Device next, Device microphone)
    {
        source = next;
        if (OperatingSystem.IsWindows() && next.Kind is "app" or "window") windowsEnabled = true;
        mic = microphone;
        preferred = source.Identity;
        if (source.Kind == "screen") lastDisplay = preferred;
        if (AudioOnly) zoomed = false;
        if (OperatingSystem.IsMacOS()) native?.Send(Request.RetainGrant, 0, source.id);
        history?.Remember(source);
        if (!AudioOnly) expanded = true;
        RefreshText();
        Restart();
        Changed?.Invoke();
    }

    internal void RecordingStarted()
    {
        live = true;
        history?.Remember(source);
        Controls();
    }

    internal void RecordingEnding()
    {
        live = false;
        if (choosing) StopPreview();
        Controls();
    }

    internal void ChangeCompleted(bool success)
    {
        if (pending is not { } change) return;
        pending = null;
        Controls();
        if (!live) return;
        if (success)
        {
            lastFrame = null;
            Apply(change.Source, change.Mic);
        }
        else
        {
            native?.Send(Request.RetainGrant, 0, source.id);
            Restart();
        }
    }

    void Controls()
    {
        bool enabled = (!recording || live) && !choosing && pending == null;
        SourceButton.IsEnabled = MicButton.IsEnabled = Rescan.IsEnabled = Sharing.IsEnabled =
            ChangePreview.IsEnabled = enabled;
        TestButton.IsVisible = Level.IsVisible = !recording;
    }
}
