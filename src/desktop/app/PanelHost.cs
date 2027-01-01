using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Input;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Threading;

namespace Notchscribe.Desktop;

internal sealed partial class PanelHost : IDisposable
{
    internal readonly PanelView Panel = new();
    internal readonly Window Window;
    internal readonly Mac? MenuBar;
    readonly WindowsTray? tray;
    readonly IClassicDesktopStyleApplicationLifetime desktop;
    int presentation;
    bool quitAfterSave;
    bool bottom = OperatingSystem.IsWindows(), closing, pending;
    internal Anchor Target { get; private set; }

    internal PanelHost(IClassicDesktopStyleApplicationLifetime desktop, Preferences? loaded)
    {
        this.desktop = desktop;
        real = loaded != null;
        if (loaded != null)
        {
            preferences = loaded;
            Panel.Review.EnableRecovery(Path.Combine(Preferences.Root, "Drafts"));
        }
        if (preferences.Saved) SetDefaultRoute();
        Window = new Window
        {
            Title = "Notchscribe Desktop",
            Width = Anchor.Width,
            Height = Anchor.InitialHeight,
            WindowStartupLocation = WindowStartupLocation.Manual,
            CanResize = false,
            ShowInTaskbar = false,
            Topmost = true,
            WindowDecorations = WindowDecorations.None,
            Background = Brushes.Transparent,
            BorderThickness = new Thickness(0),
            BorderBrush = Brushes.Transparent,
            Content = Panel,
            TransparencyLevelHint = OperatingSystem.IsMacOS()
                ? [WindowTransparencyLevel.Transparent]
                : [WindowTransparencyLevel.AcrylicBlur, WindowTransparencyLevel.Blur, WindowTransparencyLevel.None]
        };
        if (OperatingSystem.IsMacOS())
        {
            MenuBar = new Mac(Window, OnMacAction);
            Panel.ActualThemeVariantChanged += (_, _) => Appearance();
            Appearance();
        }
        else if (OperatingSystem.IsWindows())
        {
            Panel.Sheet.Classes.Add("acrylic");
            tray = new WindowsTray(Window, Toggle, Open, Quit, Panel.Recording.ToggleMute, Notifications, ShowSettings, OpenBoard);
            Window.PropertyChanged += (_, e) =>
            {
                if (e.Property == TopLevel.ActualTransparencyLevelProperty && Window.IsVisible)
                    UpdateMaterial();
            };
        }
        else throw new PlatformNotSupportedException("This demo targets macOS and Windows.");

        Panel.Review.NoteSaved += () =>
        {
            if (BoardWindow != null || WidgetWindow != null || Panel.Board.IsVisible)
                _ = Panel.Board.Session.Refresh();
        };
        Panel.Board.BoardRequested += OpenBoard;
        Panel.Board.Session.Idle += () => { if (quitAfterSave && !closing) Quit(); };
        Panel.StatusChanged += UpdateIndicator;
        UpdateIndicator(Panel.Status);
        if (desktop.Args is not ["--test-shell", _])
        {
            Panel.LiveBoard = desktop.Args is not ["--test-record", _];
            if (OperatingSystem.IsMacOS())
            {
                if (Panel.LiveBoard) Panel.Recording.Media.Attach(Window, new MacDevice());
                Panel.Recording.AttachRecorder(new MacRecordingDevice());
                if (desktop.Args is not ["--test-record", var testDir] || File.Exists(Path.Combine(testDir, "speech.wav")))
                {
                    var review = new MacReviewService();
                    macReview = review;
                    Panel.AttachReview(review);
                }
                Panel.PrivacyText.Text = "Audio, screenshots and transcription stay on this Mac. Generate note shares spoken text, markers and typed points with the named assistant. Tasks use your local Markdown board. Voiceprints stay on this Mac when recognition is enabled.";
            }
            else
            {
                var display = new WindowsDevice(Window);
                var review = new WindowsReviewService(WindowsPaths.Local());
                Panel.Recording.Media.Attach(Window, display);
                Panel.Recording.AttachRecorder(new WindowsRecordingDevice(display, review));
                Panel.Recording.ConfigureSpeech(review.Paths.Models);
                winReview = review;
                if (preferences.Saved) review.Apply(preferences);
                Panel.AttachReview(review);
                Panel.PrivacyText.Text = "Audio and optional display snapshots stay in your recordings folder. Transcription runs locally. Generate note sends spoken text, markers and typed points to the selected assistant. Save to Notion shares the approved note and transcript. Voiceprints stay in local app data when enabled for a call. Today uses your local Markdown board.";
            }
            Panel.Recording.CaptureChanged += active => {
                Panel.DraftTab.IsEnabled = Panel.TodayTab.IsEnabled = Panel.PeopleTab.IsEnabled = !active;
                if (!active && quitAfterSave) Quit();
            };
            Panel.Recording.Attention += () => { if (!closing && !Window.IsVisible) ShowPanel(userInitiated: false); };
            void OnIdle() { if (quitAfterSave && !Panel.Recording.IsCapturing && !Panel.Busy) Quit(); }
            Panel.Review.Idle += OnIdle;
            Panel.Library.Idle += OnIdle;
            Panel.Board.Idle += OnIdle;
            desktop.ShutdownRequested += (_, args) => {
                if (Panel.Recording.IsCapturing || Panel.Busy || BoardWindow?.Editing == true) { args.Cancel = true; Quit(); }
            };
        }
        Panel.QuitRequested += Quit;
        Panel.Body.SizeChanged += (_, _) => RequestFit();
        Panel.SettingsRequested += ShowSettings;
        if (real) StartPreferences();
        Panel.HideRequested += Hide;
        Window.KeyDown += (_, e) =>
        {
            if (e.Key == Key.OemComma && e.KeyModifiers is KeyModifiers.Meta or KeyModifiers.Control)
            { ShowSettings(); e.Handled = true; }
            if (e.Key == Key.B && e.KeyModifiers == (KeyModifiers.Alt | KeyModifiers.Control))
            { OpenBoard(); e.Handled = true; }
            if (e.Key == Key.R && e.KeyModifiers == (KeyModifiers.Alt | KeyModifiers.Control) && Panel.Recording.IsVisible)
            {
                Panel.Recording.ToggleCall(); e.Handled = true;
            }
            if (e.Key == Key.Escape) { if (!Panel.CancelEdit()) Hide(); e.Handled = true; }
            if (e.Key == Key.Q && (e.KeyModifiers.HasFlag(KeyModifiers.Meta) ||
                e.KeyModifiers.HasFlag(KeyModifiers.Control))) { Quit(); e.Handled = true; }
        };
        Window.Deactivated += (_, _) =>
        {
            if (!Window.IsVisible || closing || Panel.KeepOpen) return;
            tray?.RememberDeactivation();
            Hide();
        };
        Window.Closing += (_, e) =>
        {
            if (!closing && e.CloseReason == WindowCloseReason.WindowClosing)
            {
                e.Cancel = true;
                Hide();
            }
        };
        Window.Screens.Changed += (_, _) =>
        {
            if (closing || !Window.IsVisible) return;
            Target = AnchorNow();
            Place();
            Panel.Recording.Media.DisplaysChanged();
        };
    }

    void UpdateIndicator(DesktopStatus status)
    {
        if (closing) return;
        MenuBar?.Update(status);
        tray?.Update(status);
    }

    void Notifications()
    {
        Open();
        Panel.ShowNotifications();
    }

    void OnMacAction(int action)
    {
        // AppKit runs on the UI thread. Only dismiss the presentation that saw the click.
        var token = presentation;
        if (action == 3 && Panel.KeepOpen) return;
        Dispatcher.UIThread.Post(() =>
        {
            if (closing) return;
            switch (action)
            {
                case 0: Toggle(); break;
                case 1: Open(); break;
                case 2: Quit(); break;
                case 3 when presentation == token && !Panel.KeepOpen: Hide(); break;
                case 4: Panel.Recording.ToggleMute(); break;
                case 5: Notifications(); break;
                case 6: ShowSettings(); break;
                case 7: OpenBoard(); break;
            }
        });
    }

    void Appearance() => MenuBar?.SetAppearance(Panel.ActualThemeVariant == ThemeVariant.Dark);
    Anchor AnchorNow() => MenuBar?.ReadAnchor() ?? tray!.ReadAnchor();

    void Toggle()
    {
        if ((Window.IsVisible && Target.Area == AnchorNow().Area) || pending) Hide();
        else Open();
    }

    bool refitQueued;
    void RequestFit()
    {
        if (refitQueued) return;
        refitQueued = true;
        Dispatcher.UIThread.Post(() =>
        {
            refitQueued = false;
            if (closing || !Window.IsVisible || Panel.Body.Bounds.Height <= 0) return;
            // Keep the header and outer insets fixed. Scroll only above the work area limit.
            var chrome = Panel.Bounds.Height - Panel.Viewport.Bounds.Height;
            var height = (int)Math.Ceiling(Panel.Body.Bounds.Height + chrome);
            if (height == ContentHeight) return;
            ContentHeight = height;
            Place();
        }, DispatcherPriority.Background);
    }

    internal int ContentHeight { get; private set; } = Anchor.InitialHeight;
    void Place()
    {
        var rect = Target.Place(bottom, ContentHeight);
        Window.Width = rect.Width / Target.UnitsPerDip;
        Window.Height = rect.Height / Target.UnitsPerDip;
        Window.Position = rect.Position;
    }

    internal void Open() => ShowPanel(userInitiated: true);

    async void ShowPanel(bool userInitiated)
    {
        if (closing || opening) return;
        if (PreferencesWindow?.InSetup == true) { PreferencesWindow.Activate(); return; }
        var token = ++presentation;
        pending = true;
        Target = AnchorNow();
        // The first NSStatusItem frame can arrive after the initial layout.
        for (int i = 0; MenuBar is { Ready: false } && i < 10; i++)
        {
            await Task.Delay(40);
            if (closing || presentation != token) return;
            Target = AnchorNow();
        }
        pending = false;
        Place();
        if (!Window.IsVisible) Window.Show();
        Place();
        if (Panel.Board.IsVisible) Panel.Board.Reload();
        if (Panel.Library.IsVisible) Panel.Library.Reload(Panel.Review.CurrentFolder);
        Panel.Recording.Media.SetOpen(true, userInitiated);
        RequestFit();
        UpdateMaterial();
        Window.Activate();
        MenuBar?.SetVisible(true);
        tray?.Activate();
    }

    void UpdateMaterial()
    {
        bool glass = MenuBar != null ? MenuBar.Material != 0 :
            Window.ActualTransparencyLevel == WindowTransparencyLevel.AcrylicBlur ||
            Window.ActualTransparencyLevel == WindowTransparencyLevel.Blur;
        GlassAvailable = glass;
        Panel.SetGlass(preferences.Glass && glass);
    }

    internal void Hide()
    {
        ++presentation;
        pending = false;
        Panel.Review.FlushEdits();
        if (!Window.IsVisible) return;
        Panel.Library.Stop();
        Panel.Recording.Media.SetOpen(false);
        MenuBar?.SetVisible(false);
        Window.Hide();
    }

    internal void Quit()
    {
        if (Panel.Recording.IsCapturing)
        {
            quitAfterSave = true;
            Panel.Recording.FinishRecording(false);
            return;
        }
        if (PreferencesWindow?.Working == true) { PreferencesWindow.Activate(); return; }
        if (Panel.Busy)
        {
            quitAfterSave = true;
            Hide();
            return;
        }
        if (BoardWindow?.Editing == true)
        {
            quitAfterSave = false;
            BoardWindow.Activate();
            return;
        }
        if (!Panel.Review.FlushEdits())
        {
            quitAfterSave = false;
            Panel.Select(1);
            Open();
            return;
        }
        closing = true;
        desktop.Shutdown();
    }

    public void Dispose()
    {
        closing = true;
        Panel.Review.FlushEdits();
        StopPreferences();
        Panel.Recording.Media.Release();
        MenuBar?.Dispose();
        tray?.Dispose();
    }
}
