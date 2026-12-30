using Avalonia;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Platform.Storage;

namespace Notchscribe.Desktop;

public partial class PanelView : UserControl
{
    public PanelView()
    {
        InitializeComponent();
        AttachStatus();
        People.Changed += SyncNames;
        Board.Editing += () => Viewport.Offset = default;
        Reader.SetSize(Recording.CaptionSize);
        Recording.FontChanged += size => { CaptionSize.Text = $"{size} pt"; Reader.SetSize(size); };
        Recording.ReadFile.Click += OpenTranscript;
        Reader.Smaller.Click += Smaller;
        Reader.Larger.Click += Larger;
        Reader.Back.Click += (_, _) => Select(readerOrigin);
        SyncNames();
        Recording.Stopped += () => Select(1);
        Draft.Saved += (tasks, project) => { Today.Receive(tasks, project); Select(2); };
        ActualThemeVariantChanged += (_, _) => SyncAppearance();
        SyncAppearance();
    }

    int readerOrigin;
    internal bool LiveBoard { get; set; }
    internal bool Busy => Review.Busy || Board.Busy || Library.Busy;
    internal void AttachReview(IReviewService device)
    {
        Board.Attach(device);
        Library.Attach(device);
        Library.Editing += () => Viewport.Offset = default;
        Review.Attach(device);
        Recording.Completed += (folder, transcribe, notice) =>
        {
            Review.AddMeeting(folder, transcribe, notice);
            if (transcribe) Select(1);
        };
        Review.OpenTranscript += async path =>
        {
            readerOrigin = 1;
            try
            {
                await using var stream = File.OpenRead(path);
                await ReadTranscript(stream);
            }
            catch (Exception) { ShowTranscript("Could not open this recording’s transcript."); }
        };
        ToolTip.SetTip(DraftTab, device.CanGenerate ? "Transcripts and meeting notes" : "Local transcripts");
    }

    int navigation;
    bool pickingFile;
    internal bool KeepOpen => pickingFile || Review.PickingFolder || Recording.KeepOpen;

    async void OpenTranscript(object? sender, RoutedEventArgs e)
    {
        if (Recording.IsCapturing || pickingFile || TopLevel.GetTopLevel(this) is not Window host) return;
        readerOrigin = 0;
        var token = navigation;
        try
        {
            pickingFile = true;
            Recording.Activate(false);
            var files = await host.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                Title = "Open a notchscribe transcript",
                FileTypeFilter = [new FilePickerFileType("Markdown transcript") { Patterns = ["*.md"] }],
                AllowMultiple = false
            });
            pickingFile = false;
            if (files.Count == 0 || !host.IsVisible || token != navigation) return;
            using var file = files[0];
            await using var stream = await file.OpenReadAsync();
            if (host.IsVisible && token == navigation) await ReadTranscript(stream);
        }
        catch (Exception)
        {
            if (host.IsVisible && token == navigation)
                ShowTranscript("Could not open this file. Check that you can read it.");
        }
        finally
        {
            pickingFile = false;
            if (Recording.IsVisible) Recording.Activate(true);
        }
    }

    internal async Task ReadTranscript(Stream input)
    {
        ShowTranscript("Reading locally…");
        var token = navigation;
        try
        {
            var lines = await DesktopCore.ReadTranscriptAsync(input);
            if (token == navigation) Reader.Show(lines);
        }
        catch (Exception ex)
        {
            if (token != navigation) return;
            Reader.Show([], ex is System.ComponentModel.Win32Exception ?
                "The Swift reader is unavailable. Check your installation." :
                "Could not read the transcript. Choose a notchscribe Markdown file up to 8 MB.");
        }
    }

    void ShowTranscript(string message)
    {
        Fold(null);
        Recording.Activate(false);
        Recording.IsVisible = Review.IsVisible = false;
        Reader.IsVisible = true;
        Reader.Show([], message);
        Viewport.Offset = default;
    }

    private void SyncAppearance() => AppearanceIcon.Kind =
        ActualThemeVariant == ThemeVariant.Dark ? "sun" : "moon";

    private void ChangeAppearance(object? sender, RoutedEventArgs e) =>
        Application.Current!.RequestedThemeVariant = ActualThemeVariant == ThemeVariant.Dark ? ThemeVariant.Light : ThemeVariant.Dark;

    internal event Action? MoveRequested;
    internal event Action? HideRequested;
    bool useGlass = true;
    internal void UpdatePositionIcon(bool bottom)
    {
        PositionIcon.Kind = bottom ? "upper" : "corner";
        ToolTip.SetTip(PreviewPosition, bottom ? "Move below the menu bar" : "Move to the bottom right");
    }
    private void ChangePosition(object? sender, RoutedEventArgs e) => MoveRequested?.Invoke();
    private void ClosePreview(object? sender, RoutedEventArgs e) => HideRequested?.Invoke();
    private void ChangeGlass(object? sender, RoutedEventArgs e) => SetGlass(!useGlass);
    internal void SetGlass(bool enabled)
    {
        useGlass = enabled;
        GlassIcon.Kind = enabled ? "layers" : "opaque";
        ToolTip.SetTip(PreviewGlass, enabled ? "Use a solid background" : "Use a glass background");
        Sheet.Classes.Set("solid", !enabled);
    }
    private void OpenRecording(object? sender, RoutedEventArgs e) => Select(0);
    private void OpenDraft(object? sender, RoutedEventArgs e) => Select(1);
    private void OpenToday(object? sender, RoutedEventArgs e) => Select(2);
    internal event Action? QuitRequested;
    void OpenPeople(object? sender, RoutedEventArgs e) => Select(3);
    void QuitPreview(object? sender, RoutedEventArgs e) => QuitRequested?.Invoke();
    void SyncNames() => Recording.SetNames(People.Names);
    void Smaller(object? sender, RoutedEventArgs e) => Recording.Adjust(-1);
    void Larger(object? sender, RoutedEventArgs e) => Recording.Adjust(1);
    void Timestamps(object? sender, RoutedEventArgs e) => Recording.ShowTimestamps(ShowTimes.IsChecked == true);
    void ShowSettings(object? sender, RoutedEventArgs e) => Fold(Preferences);
    internal void ShowMacDefaults(string summary)
    {
        MacDefaults.Text = summary;
        MacSettings.IsVisible = true;
    }
    void More(object? sender, RoutedEventArgs e) => Fold(Options);
    void Fold(Border? open)
    {
        foreach (var box in new[] { Preferences, Options, Notice }) box.IsVisible = box == open && !box.IsVisible;
        if (open?.IsVisible == true)
            Avalonia.Threading.Dispatcher.UIThread.Post(() => Viewport.ScrollToEnd(), Avalonia.Threading.DispatcherPriority.Background);
    }
    internal bool CancelEdit()
    {
        if (Preferences.IsVisible || Options.IsVisible || Notice.IsVisible) { Fold(null); return true; }
        if (Reader.IsVisible) { Select(readerOrigin); return true; }
        if (Board.IsVisible && Board.CancelEdit()) return true;
        if (Library.IsVisible && Library.CancelEdit()) return true;
        if (Draft.IsVisible && Draft.CloseEditor()) return true;
        return Recording.IsVisible && Recording.CancelQuestion();
    }

    internal void Select(int selected)
    {
        if (Recording.IsCapturing && selected != 0) return;
        Fold(null);
        navigation++;
        if (Reader.IsVisible) { Reader.IsVisible = false; Reader.Show([]); }
        Button[] tabs = [RecordTab, DraftTab, TodayTab, PeopleTab];
        if (selected != 3) Library.Stop();
        if (selected == 2 && LiveBoard) Board.Reload();
        if (selected == 3 && Review.EnabledForDevice) Library.Reload(Review.CurrentFolder);
        Control[] views = [Recording, Review.EnabledForDevice ? Review : Draft,
            LiveBoard ? Board : Today, Review.EnabledForDevice ? Library : People];
        for (var i = 0; i < tabs.Length; i++)
        {
            tabs[i].Classes.Set("chosen", i == selected);
            views[i].IsVisible = i == selected;
        }
        Recording.Activate(selected == 0);
        if (selected == 1 && !Review.EnabledForDevice) Draft.SetMarker(Recording.LastPoint);
        Viewport.Offset = default;
    }
}
