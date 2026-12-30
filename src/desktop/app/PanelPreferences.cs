using Avalonia;
using Avalonia.Controls;
using Avalonia.Styling;
using Avalonia.Threading;
using System.Text.Json;

namespace Notchscribe.Desktop;

internal sealed partial class PanelHost
{
    readonly bool real;
    Preferences preferences = new();
    bool opening;
    WindowsReviewService? winReview;
    MacReviewService? macReview;
    internal SettingsWindow? PreferencesWindow { get; private set; }
    internal bool GlassAvailable { get; private set; }
    readonly DispatcherTimer daily = new() { Interval = TimeSpan.FromMinutes(1) };
    TaskWidget? widget;
    bool Blocked => Panel.Busy || Panel.Recording.IsCapturing || Panel.Recording.Media.Busy;

    void StartPreferences()
    {
        Preferences.Log("Desktop started");
        if (preferences.Saved) ApplyAppearance();
        daily.Tick += (_, _) => ScheduledActions();
        daily.Start();
        Dispatcher.UIThread.Post(ScheduledActions);
    }

    void StopPreferences()
    {
        daily.Stop();
        widget?.Close();
        PreferencesWindow?.Close();
    }

    internal void Start()
    {
        if (real && desktop.Args is ["--providers"]) ShowSettings(false, 2);
        else if (real && !File.Exists(Preferences.FileName) && !File.Exists(GuideSeen)) ShowSettings(true);
        else Open();
    }

    static string GuideSeen => Path.Combine(Preferences.Root, "setup-shown");
    void ShowSettings() => ShowSettings(false);

    async void ShowSettings(bool guide, int page = 0)
    {
        if (PreferencesWindow is { } window) { window.Activate(); return; }
        if (opening || closing) return;
        if (Panel.Recording.IsCapturing)
        {
            Panel.Notify("Finish the recording before opening Settings.");
            Notifications();
            return;
        }
        opening = true;
        try
        {
            var edit = real ? Preferences.Load(Preferences.FileName) :
                JsonSerializer.Deserialize<Preferences>(JsonSerializer.Serialize(preferences))!;
            if (real) await edit.Defaults();
            else edit.Vault = edit.Tasks = Path.GetTempPath();
            if (closing) return;
            edit.Size = Panel.Recording.CaptionSize;
            bool navigated = false;
            var dialog = new SettingsWindow(edit, SavePreferences, index =>
            {
                if (Panel.Recording.IsCapturing) return;
                navigated = true;
                Hide();
                Panel.Select(index);
                Open();
            }, () => Blocked);
            PreferencesWindow = dialog;
            dialog.Closed += (_, _) =>
            {
                PreferencesWindow = null;
                if (closing) return;
                if (quitAfterSave) { Quit(); return; }
                if (!navigated || !Window.IsVisible) Dispatcher.UIThread.Post(Open);
            };
            Hide();
            dialog.Select(guide ? SettingsWindow.Pages.Length : page);
            dialog.Show();
            if (guide)
            {
                try { File.WriteAllText(GuideSeen, ""); }
                catch (Exception) { Preferences.Log("Could not remember setup dismissal"); }
            }
            dialog.Activate();
        }
        catch (Exception ex)
        {
            PreferencesWindow = null;
            if (real) Preferences.Log("Cannot open settings · " + ex.GetType().Name);
            Panel.Notify("Cannot open settings. Check the Desktop configuration and app installation.");
            if (!closing) { opening = false; Open(); Panel.ShowNotifications(); }
        }
        finally { opening = false; }
    }

    void SavePreferences(Preferences next)
    {
        bool moved = preferences.Recordings != next.Recordings;
        if (moved && Panel.Review.HasDraft)
            throw new InvalidOperationException("Save your pending note before switching recording folders.");
        if (next.Tasks != preferences.Tasks && Panel.Board.Form.IsVisible)
            throw new InvalidOperationException("Finish editing the task before switching boards.");
        if (real) next.Save(Preferences.FileName);
        if (real && next.Evening && (!preferences.Evening || next.Tasks != preferences.Tasks))
            MarkBoardStart();
        preferences = next;
        ApplyAppearance();
        if (!real) return;
        SetDefaultRoute();
        winReview?.Apply(next);
        macReview?.Send("reloadSettings", "", "");
        if (moved) Panel.Review.ChangeFolder();
        if (Panel.Board.IsVisible) Panel.Board.Reload();
        Preferences.Log("Desktop settings saved");
        ScheduledActions();
    }

    void SetDefaultRoute()
    {
        Panel.Review.InitialRoute = preferences.Destination switch
        {
            "cartella" => "folder", "notion" => "notion", _ => "obsidian"
        };
    }

    void ApplyAppearance()
    {
        Application.Current!.RequestedThemeVariant = preferences.Theme switch
        {
            "Light" => ThemeVariant.Light, "Dark" => ThemeVariant.Dark, _ => ThemeVariant.Default
        };
        bottom = preferences.Bottom;
        Panel.SetTextSize(preferences.PanelTextSize);
        Panel.Recording.Configure(preferences);
        Panel.Recording.StopOnEnd = preferences.StopOnEnd;
        UpdateMaterial();
        if (!real) return;
        if (preferences.Widget)
        {
            if (widget == null)
            {
                widget = new TaskWidget(Panel.Board, () => { Panel.Select(2); Open(); });
                widget.Closed += (_, _) => widget = null;
                widget.Show();
            }
            widget.Refresh();
        }
        else widget?.Close();
    }

    static bool OnceToday(string name)
    {
        var path = Path.Combine(Preferences.Root, name);
        try
        {
            if (File.Exists(path) && File.GetLastWriteTime(path).Date == DateTime.Today) return false;
            Directory.CreateDirectory(Preferences.Root);
            File.WriteAllText(path, "");
            return true;
        }
        catch (Exception) { return false; }
    }

    static string LastBoardCheck => Path.Combine(Preferences.Root, "board-check");
    static void MarkBoardStart()
    {
        try { File.WriteAllText(LastBoardCheck, ""); }
        catch (Exception) { Preferences.Log("Could not save board schedule"); }
    }

    internal static bool EveningDue(DateTime now, DateTime last)
    {
        var evening = now.Date.AddHours(19);
        if (now < evening) evening = evening.AddDays(-1);
        return last < evening;
    }

    async void ScheduledActions()
    {
        if (closing || Blocked || PreferencesWindow != null) return;
        widget?.Refresh();
        if (preferences.Evening && Panel.Board.CanCheck)
        {
            if (!File.Exists(LastBoardCheck)) MarkBoardStart();
            else if (EveningDue(DateTime.Now, File.GetLastWriteTime(LastBoardCheck)) &&
                     Panel.Board.CheckOpen?.Invoke() == true)
            {
                MarkBoardStart();
                Panel.Notify("Evening check started. Review suggestions in Today.");
            }
        }
        if (!preferences.CheckUpdates || !OnceToday("release-check")) return;
        try
        {
            var result = await DesktopUpdates.Check();
            if (!closing && result.StartsWith("Update available")) Panel.Notify(result);
        }
        catch (Exception) { Preferences.Log("Desktop update check unavailable"); }
    }
}

internal sealed class TaskWidget : Window
{
    readonly BoardView board;
    readonly StackPanel rows = new() { Spacing = 6, Margin = new Thickness(14) };
    bool refreshing;

    internal TaskWidget(BoardView board, Action open)
    {
        this.board = board;
        Title = "Notchscribe · Today";
        ShowActivated = false;
        Width = 286;
        SizeToContent = SizeToContent.Height;
        CanResize = false;
        Content = rows;
        var button = new Button { Content = "Open Today  →" };
        button.Click += (_, _) => open();
        rows.Children.Add(button);
    }

    internal async void Refresh()
    {
        if (refreshing) return;
        refreshing = true;
        try
        {
            var data = await board.Send(new("list"));
            if (data.Error != null) throw new InvalidDataException();
            while (rows.Children.Count > 1) rows.Children.RemoveAt(1);
            foreach (var task in data.Tasks.Where(t => t.Status != "Done").OrderBy(t => t.Due ?? "9999").Take(6))
                rows.Children.Add(new TextBlock { Text = task.Title, FontSize = 12,
                    TextTrimming = Avalonia.Media.TextTrimming.CharacterEllipsis });
            if (rows.Children.Count == 1) rows.Children.Add(new TextBlock { Text = "No open tasks" });
        }
        catch (Exception)
        {
            while (rows.Children.Count > 1) rows.Children.RemoveAt(1);
            rows.Children.Add(new TextBlock { Text = "Check your task folder" });
        }
        finally { refreshing = false; }
    }
}
