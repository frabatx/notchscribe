using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Threading;

namespace Notchscribe.Desktop;

public partial class RecordView : UserControl
{
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(1) };
    readonly List<string> markers = [];
    readonly HashSet<int> mutedLines = [];
    int seconds, last = 6;
    bool times, freeze;
    string[] names = ["Giulia Bianchi", "Marco Verdi"];
    internal bool Muted { get; private set; }
    internal bool Pinned { get; set; }
    internal bool Live => phase == Phase.Recording || (device == null && InCall.IsVisible);
    internal string SessionLabel => phase switch
    {
        Phase.Closing => "Finishing…",
        _ when recovering => "Reconnecting…",
        _ when Muted => "Mic off",
        _ => device == null ? "Demo call" : "Recording"
    };
    internal string TimeLabel => Clock(seconds);
    internal event Action? StatusChanged;
    internal int CaptionSize { get; private set; } = 12;
    internal bool KeepOpen => Starting || Media.Busy || (IsVisible && InCall.IsVisible && Pinned);
    internal string LastPoint { get; private set; } = "04:12   Share the revised release plan today.";
    internal event Action? Stopped;
    internal event Action<int>? FontChanged;

    static readonly (int Speaker, string It, string En)[] Sample = [
        (0,"Iniziamo dalla nuova versione.","Let’s start with the new release."),
        (1,"La versione per Mac è pronta.","The Mac version is ready."),
        (2,"Ci resta da provare il secondo monitor.","We still need to test the second display."),
        (0,"Riusciamo a pubblicare lunedì?","Can we ship on Monday?"),
        (1,"Sì, se rimandiamo l’integrazione.","Yes, if we defer the integration."),
        (2,"La proviamo con calma la prossima settimana.","We can test it in full next week."),
        (0,"Va bene, teniamo la data di lunedì.","Agreed, let’s keep the Monday release."),
        (1,"Controllo anche le impostazioni del microfono.","I’ll also check the microphone settings."),
        (2,"Oggi aggiorno il piano e ve lo mando.","I’ll update the plan and share it today."),
        (1,"Per Windows faccio una prova al 125%.","I’ll test Windows at 125% scaling."),
        (0,"Ricordiamoci della modalità scura.","Let’s check dark mode too."),
        (2,"Aggiungo entrambe le prove alla lista.","I’ll add both checks to the list.")
    ];

    public RecordView()
    {
        InitializeComponent();
        if (OperatingSystem.IsWindows())
        {
            RecognizeText.Text = "Recognize voices and read speaker names from snapshots locally";
            Shortcut.Text = "Ctrl+Alt+R";
        }
        ActualThemeVariantChanged += (_, _) => DrawLines();
        Media.Changed += RefreshInfo;
        RefreshInfo();
        ContinueCall.Click += (_, _) => CancelCountdown();
        timer.Tick += (_, _) =>
        {
            if (device != null)
            {
                seconds = (int)elapsed.Elapsed.TotalSeconds;
                StatusChanged?.Invoke();
                if (StopOnEnd && phase == Phase.Recording) CheckCall();
                if (seconds >= nextDiskCheck) CheckRecordingSpace();
                return;
            }
            seconds++;
            StatusChanged?.Invoke();
            if (seconds % 5 == 0 && last < Sample.Length - 1) { last++; if (Muted && Sample[last].Speaker == 2) mutedLines.Add(last); DrawLines(); }
        };
    }

    internal void Freeze() { freeze = true; timer.Stop(); }
    internal void Activate(bool active) => Media.SetActive(active);
    internal void SetNames(string[] value) { names = value; DrawLines(); }
    static string Clock(int n) => n < 3600 ? $"{n / 60:00}:{n % 60:00}" : $"{n / 3600}:{n / 60 % 60:00}:{n % 60:00}";
    void Recognition(object? sender, RoutedEventArgs e)
    {
        if (device != null) VoiceConsent.IsVisible = Recognize.IsChecked == true;
        else if (Lines != null) DrawLines();
    }
    void RefreshInfo()
    {
        PresetName.Text = ActivePreset == null ? Media.PresetLabel :
            (ActivePreset.WriteNote ? "Auto draft · " : "") + ActivePreset.Name;
    }

    bool defaultVoices;
    internal void Configure(Preferences p)
    {
        CustomPresets = p.Presets;
        ActivePreset = CustomPresets.FirstOrDefault(x => x == ActivePreset);
        defaultVoices = p.Voices;
        ResetConsent();
        Adjust(p.Size - CaptionSize);
        ChooseLanguage(p.Captions);
        ShowTimestamps(p.Times);
        RefreshInfo();
    }

    void ResetConsent()
    {
        if (device == null) return;
        Recognize.IsChecked = ActivePreset?.Voices ?? defaultVoices;
        VoiceConsent.IsVisible = Recognize.IsChecked == true;
    }

    internal List<RecordingPreset> CustomPresets = [];
    internal RecordingPreset? ActivePreset { get; private set; }
    void PresetMenu(object? sender, RoutedEventArgs e)
    {
        var items = new[] { "Full screen", "Application…", "Window…", "Teams call", "Audio only", "Test (transcript only)" }
          .Where(name => OperatingSystem.IsMacOS() || name != "Teams call" &&
              (WindowsTarget.Supported || name is not ("Application…" or "Window…")))
          .Where(name => device == null || name != "Test (transcript only)")
          .Select(name => (name, (Action)(() => SelectPreset(name))));
        Choices.Show(PresetButton, items.Concat(CustomPresets.Select(p =>
            (p.Name, (Action)(() => SelectPreset(p.Name))))));
    }
    internal void SelectPreset(string name)
    {
        var preset = CustomPresets.FirstOrDefault(p => p.Name == name);
        Media.Preset(preset?.Source ?? name, () =>
        {
            ActivePreset = preset;
            ResetConsent();
            RefreshInfo();
        });
    }
    void LanguageMenu(object? sender, RoutedEventArgs e) =>
        Choices.Show(LanguageButton, new[] { "Italian", "English", "Off" }.Select(name => (name, (Action)(() => ChooseLanguage(name)))));
    internal void ChooseLanguage(string name)
    {
        Language.Text = name; UpdateSpeech(); DrawLines();
    }
    internal void ShowTimestamps(bool enabled) { times = enabled; DrawLines(); }
    void Increase(object? sender, RoutedEventArgs e) => Adjust(1);
    void Decrease(object? sender, RoutedEventArgs e) => Adjust(-1);
    internal void Adjust(int delta)
    {
        CaptionSize = Math.Clamp(CaptionSize + delta, 11, 16);
        FontChanged?.Invoke(CaptionSize);
        DrawLines();
    }

    WindowsModels? models;
    bool downloading, repair, repairFinal;
    internal void ConfigureSpeech(WindowsModels local)
    {
        models = local;
        DownloadModels.Click += (_, _) => Install(local, DownloadModels);
        FinalModel.Click += (_, _) => Install(local.Final, FinalModel);
        async void Install(WindowsModels selected, Button button)
        {
            if (IsCapturing || downloading) return;
            downloading = true;
            StartButton.IsEnabled = DownloadModels.IsEnabled = FinalModel.IsEnabled = false;
            var progress = new Progress<(int Done, int Total)>(mb =>
            {
                if (downloading) button.Content = $"Downloading · {mb.Done} / {mb.Total} MB";
            });
            try
            {
                await Task.Run(() => selected.Install(progress));
                if (selected.IsFinal) repairFinal = false; else repair = false;
                Feedback(selected.IsFinal ? "Parakeet ready for new final transcripts." :
                    "Speech models ready. You can also transcribe earlier recordings.");
            }
            catch { Feedback("Download failed. Check your connection and free space, then try again."); }
            finally
            {
                downloading = false;
                StartButton.IsEnabled = DownloadModels.IsEnabled = FinalModel.IsEnabled = true;
                UpdateSpeech();
            }
        }
        UpdateSpeech();
        if (local.Installed) CheckModels(local);
        if (local.InstalledFinal is { } final) CheckModels(final);
    }

    async void CheckModels(WindowsModels local)
    {
        try { if (await Task.Run(local.Verified)) return; }
        catch { /* Offer a repair instead of loading invalid model files. */ }
        if (local.IsFinal) repairFinal = true; else repair = true;
        UpdateSpeech();
    }

    void UpdateSpeech()
    {
        if (models == null) return;
        DownloadModels.IsVisible = repair || !models.Installed;
        DownloadModels.Content = repair ? "Repair speech models" : "Download local speech models · 130 MB";
        FinalModel.IsVisible = !repair && models.Installed;
        var final = models.InstalledFinal;
        FinalModel.IsEnabled = repairFinal || final?.MixedPrecision != true;
        FinalModel.Content = repairFinal ? "Repair Parakeet v3" : final switch
        {
            { MixedPrecision: true } => "Final transcript · Parakeet v3",
            { MixedPrecision: false } => "Upgrade Parakeet v3 · 73 MB",
            _ => "Improve final transcripts · Parakeet v3 · 726 MB"
        };
        Recognize.IsEnabled = !repair && models.Installed && Language.Text != "Off";
        if (!Recognize.IsEnabled) Recognize.IsChecked = false;
    }

    void DrawLines()
    {
        bool on = InCall.IsVisible && Language.Text != "Off" && (models == null || models.Installed);
        FontTools.IsVisible = Transcript.IsVisible = on;
        if (!on) return;
        Smaller.IsEnabled = CaptionSize > 11; Larger.IsEnabled = CaptionSize < 16;
        bool italian = Language.Text == "Italian";
        bool dark = ActualThemeVariant == ThemeVariant.Dark;
        Lines.Children.Clear();
        void AddLine(string label, string name, string words, bool me)
        {
            var line = new TextBlock { FontSize = CaptionSize, TextWrapping = TextWrapping.Wrap, LineHeight = CaptionSize + 3 };
            ToolTip.SetTip(line, label);
            if (times) line.Inlines!.Add(new Run(label + "   ") { FontSize = 11, Foreground = Brush.Parse(dark ? "#CBD0DB" : "#50576B") });
            line.Inlines!.Add(new Run(name + "  ")
            {
                FontWeight = FontWeight.SemiBold,
                Foreground = Brush.Parse(me ? (dark ? "#65E7BA" : "#006B4C") : (dark ? "#8CC3FF" : "#0954BA"))
            });
            line.Inlines.Add(new Run(words));
            Lines.Children.Add(line);
        }
        if (device != null)
        {
            if (live.Length == 0) Lines.Children.Add(new TextBlock { Text = "Waiting for live captions…", FontSize = CaptionSize });
            foreach (var row in live) AddLine(row.Timestamp, row.Name, row.Text, row.Speaker == "Tu");
        }
        else for (int i = 0; i <= last; i++)
        {
            var (speaker, it, en) = Sample[i];
            bool me = speaker == 2;
            if (mutedLines.Contains(i)) continue;
            var name = me ? (italian ? "Tu" : "You") :
                Recognize.IsChecked == true && names[speaker].Length > 0 ? names[speaker].Split(' ')[0] :
                (italian ? "Voce " : "Voice ") + (speaker + 1);
            AddLine(Clock(i * 5), name, italian ? it : en, me);
        }
        Dispatcher.UIThread.Post(() => TranscriptScroll.ScrollToEnd(), DispatcherPriority.Background);
    }

    internal void ToggleCall() { if (Starting || InCall.IsVisible) Stop(null, null); else Start(null, null); }
    void Start(object? sender, RoutedEventArgs? e)
    {
        if (device != null) { StartRecording(); return; }
        Media.StopTest();
        mutedLines.Clear(); markers.Clear(); MarkText.Text = "Mark moment"; last = 6; seconds = 30;
        PresetRow.IsVisible = Setup.IsVisible = false;
        InCall.IsVisible = true;
        StatusChanged?.Invoke();
        DrawLines();
        if (!freeze) timer.Start();
    }
    internal void ToggleMute()
    {
        if (!Live) return;
        Muted = !Muted;
        if (phase == Phase.Recording) device?.SetMuted(Muted);
        if (Muted) { Media.StopTest(); MicLevel.Value = 0; }
        StatusChanged?.Invoke();
    }
    void Mark(object? sender, RoutedEventArgs? e)
    {
        var note = Point.Text?.Trim();
        device?.Mark(note ?? "");
        if (string.IsNullOrEmpty(note)) note = "Review this moment in the call.";
        markers.Add(Clock(seconds) + "   " + note);
        MarkText.Text = $"Marked · {markers.Count}";
        Point.Text = "";
    }
    void MarkOnEnter(object? sender, KeyEventArgs e) { if (e.Key == Key.Enter) { e.Handled = true; Mark(sender, e); } }
    void Stop(object? sender, RoutedEventArgs? e)
    {
        if (device != null) { FinishRecording(false); return; }
        if (!string.IsNullOrWhiteSpace(Point.Text)) Mark(sender, e);
        if (!string.IsNullOrWhiteSpace(MustInclude.Text)) markers.Add(MustInclude.Text.Trim());
        LastPoint = markers.Count > 0 ? string.Join(Environment.NewLine, markers) : "Share the revised release plan today.";
        End();
        if (PresetName.Text != "Test (transcript only)") Stopped?.Invoke();
    }
    void Confirm(object? sender, RoutedEventArgs e) { Question.IsVisible = true; Actions.IsVisible = false; }
    void Cancel(object? sender, RoutedEventArgs e) => CancelQuestion();
    internal bool CancelQuestion()
    {
        bool wasOpen = Question.IsVisible;
        Question.IsVisible = false; Actions.IsVisible = true; return wasOpen;
    }
    void Forget(object? sender, RoutedEventArgs e) { if (device != null) FinishRecording(true); else End(); }
    void End()
    {
        timer.Stop(); Media.StopTest(); CancelQuestion();
        Muted = Pinned = recovering = false;
        InCall.IsVisible = FontTools.IsVisible = false;
        StatusChanged?.Invoke();
        PresetRow.IsVisible = Setup.IsVisible = true;
        Point.Text = MustInclude.Text = "";
        markers.Clear();
    }
}
