using Avalonia.Controls;
using Avalonia.Interactivity;

namespace Notchscribe.Desktop;

public partial class MediaView
{
    static readonly Device Audio = new("audio", "Audio only");
    static readonly Device Missing = new("missing", "Choose another source…");
    IReadOnlyList<RecordingPreset> presets = [];
    // null follows the main display. Only an explicit choice pins a particular monitor.
    string? preferred, lastDisplay;
    (Device Source, Device Mic)? pending;
    bool live;
    internal event Action<string, string>? ChangeRequested;
    internal event Action? PresetChanged;
    internal RecordingPreset? ActivePreset { get; private set; }
    internal bool CanRecord => ready && source.id is not ("missing" or "screen:") && !source.needsPicker;

    internal void ConfigurePresets(IReadOnlyList<RecordingPreset> choices)
    {
        presets = choices;
        if (ActivePreset != null && !presets.Contains(ActivePreset)) ActivePreset = null;
        RefreshText();
    }

    static string PresetName(RecordingPreset preset) =>
        (preset.WriteNote ? "Auto draft · " : "Preset · ") + preset.Name;

    string ScreenName(Device display) => screens.Length > 1 ? "Entire screen · " + display.label : "Entire screen";

    void SelectPreset(RecordingPreset preset)
    {
        switch (preset.Source)
        {
            case "Audio only": SelectSource(Audio, preset); break;
            case "Application…": Pick("app", preset); break;
            case "Window…":
            case "Teams call": Pick("window", preset); break;
            case "Full screen":
                var display = screens.FirstOrDefault(d => d.Identity == lastDisplay) ?? screens.FirstOrDefault();
                if (display != null) SelectSource(display, preset);
                else if (OperatingSystem.IsMacOS()) Pick("screen", preset);
                break;
        }
    }

    void SourceMenu(object? sender, RoutedEventArgs e)
    {
        if (Busy || (recording && !live)) return;
        ShareMenu().ShowAt(SourceButton);
    }

    internal MenuFlyout ShareMenu()
    {
        var menu = new MenuFlyout();
        // Without persistent screen access the system picker owns monitor selection.
        if (OperatingSystem.IsMacOS() && screens.All(d => d.needsPicker))
            Choices.Add(menu, "Entire screen…", () => Pick("screen"));
        else
            foreach (var display in screens)
                Choices.Add(menu, ScreenName(display), () => SelectSource(display));
        if (OperatingSystem.IsMacOS() || WindowsTarget.Supported)
        {
            Choices.Add(menu, "Application…", () => Pick("app"));
            Choices.Add(menu, "Window…", () => Pick("window"));
        }
        Choices.Add(menu, "Audio only", () => SelectSource(Audio));
        if (!recording && presets.Count != 0)
        {
            menu.Items.Add(new Separator());
            foreach (var preset in presets) Choices.Add(menu, PresetName(preset), () => SelectPreset(preset));
        }
        return menu;
    }

    void UpdateDevices(Device[] list)
    {
        screens = list.Where(d => d.Kind == "screen").ToArray();
        mics = list.Where(d => d.Kind == "mic").ToArray();
        if (!recording && !choosing)
        {
            // Keep the exact choice during setup. Losing a window must never widen capture.
            if (!source.id.StartsWith("grant:"))
            {
                source = preferred switch
                {
                    null => screens.FirstOrDefault() ?? Missing,
                    "audio" => Audio,
                    _ => list.FirstOrDefault(d => d.Identity == preferred) ?? Missing
                };
                if (source.Kind == "screen") lastDisplay = source.Identity;
            }
            mic = mics.FirstOrDefault(d => d.id == mic.id) ?? new(mic.id, "Microphone unavailable");
        }
        ready = true;
        RefreshText();
        if (!choosing && !recording) Restart();
    }

    void ResetSource()
    {
        // Stop must also end screen access. Resume only on the next visit to Record.
        preview = PreviewState.Stopped;
        ActivePreset = null;
        if (OperatingSystem.IsMacOS()) native?.Send(Request.RetainGrant);
        source = screens.FirstOrDefault() ?? Missing;
        preferred = null;
        lastDisplay = source == Missing ? null : source.Identity;
    }

    // Only the recorder can confirm a live change. Until then, the current label,
    // microphone and remembered selection describe what is actually being saved.
    internal void SelectSource(Device next, RecordingPreset? preset = null)
    {
        if (next.needsPicker) { Pick("screen", preset); return; }
        Choose(next, mic, preset);
    }

    void Choose(Device next, Device microphone, RecordingPreset? preset, bool microphoneOnly = false)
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
        bool changed = ActivePreset != preset;
        ActivePreset = preset;
        Apply(next, microphone, microphoneOnly);
        if (changed) PresetChanged?.Invoke();
    }

    void Apply(Device next, Device microphone, bool microphoneOnly = false)
    {
        source = next;
        mic = microphone;
        if (!microphoneOnly && source != Missing)
            preferred = screens.Length == 1 && source.id == screens[0].id ? null : source.Identity;
        if (source.Kind == "screen") lastDisplay = source.Identity;
        if (OperatingSystem.IsMacOS()) native?.Send(Request.RetainGrant, 0, source.id);
        if (!AudioOnly) preview = PreviewState.Expanded;
        RefreshText();
        BeginPreview();
    }

    internal void RecordingStarted()
    {
        live = true;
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
        SourceButton.IsEnabled = MicButton.IsEnabled = Rescan.IsEnabled = ChangePreview.IsEnabled = enabled;
        TestButton.IsVisible = Level.IsVisible = !recording;
    }
}
