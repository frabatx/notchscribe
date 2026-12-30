using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Interactivity;

namespace Notchscribe.Desktop;

// Values cross the StudioMenu boundary. Both platforms use the recorder's
// elapsed time and mute state even when the panel is hidden.
internal enum Indicator { Idle, Working, Draft, Notice, Recording, Muted }
internal readonly record struct DesktopStatus(Indicator Icon, string Time, int Unread)
{
    internal bool Live => Icon is Indicator.Recording or Indicator.Muted;
    internal string MicAction => Icon == Indicator.Muted ? "Unmute microphone" : "Mute microphone";
}

public partial class PanelView
{
    readonly List<string> notices = [];
    int unread;
    internal event Action<DesktopStatus>? StatusChanged;
    internal DesktopStatus Status { get; private set; }

    void AttachStatus()
    {
        Recording.StatusChanged += RefreshStatus;
        Recording.Notification += Notify;
        Review.StatusChanged += RefreshStatus;
        Review.Notification += Notify;
        RefreshStatus();
    }

    internal void Notify(string message)
    {
        if (string.IsNullOrWhiteSpace(message)) return;
        notices.Insert(0, $"{DateTime.Now:HH:mm}   {message}");
        if (notices.Count > 5) notices.RemoveAt(5);
        NoticeText.Text = string.Join("\n", notices);
        unread = Math.Min(unread + 1, notices.Count);
        RefreshStatus();
    }

    internal void ShowNotifications()
    {
        if (!Notice.IsVisible) Fold(Notice);
        else Viewport.ScrollToEnd();
        unread = 0;
        RefreshStatus();
    }

    void ShowNotice(object? sender, RoutedEventArgs e)
    {
        if (Notice.IsVisible && unread == 0) Fold(null);
        else ShowNotifications();
    }

    void Keep(object? sender, RoutedEventArgs e)
    {
        Recording.Pinned = !Recording.Pinned;
        RefreshStatus();
    }

    void ToggleMicrophone(object? sender, RoutedEventArgs e) => Recording.ToggleMute();

    void RefreshStatus()
    {
        var icon = Recording.Live ? (Recording.Muted ? Indicator.Muted : Indicator.Recording)
            : Recording.IsCapturing || Review.Busy ? Indicator.Working
            : Review.HasDraft ? Indicator.Draft
            : unread > 0 ? Indicator.Notice : Indicator.Idle;
        var next = new DesktopStatus(icon, Recording.Live ? Recording.TimeLabel : "", unread);
        bool live = Recording.InCall.IsVisible;
        Tabs.IsVisible = DraftTab.IsVisible = !live;
        LiveHeader.IsVisible = live;
        if (live)
        {
            Elapsed.Text = Recording.TimeLabel;
            SessionLabel.Text = Recording.SessionLabel;
            Pin.Classes.Set("main", Recording.Pinned);
            PinLabel.Text = Recording.Pinned ? "Pinned" : "Keep open";
            MicIcon.Kind = Recording.Muted ? "mute" : "mic";
            MuteButton.IsEnabled = Recording.Live;
            MuteButton.Classes.Set("muted", Recording.Muted);
            ToolTip.SetTip(MuteButton, next.MicAction + " in this recording only");
            AutomationProperties.SetName(MuteButton, next.MicAction);
        }
        NoticeCount.Text = unread.ToString();
        NoticeBadge.IsVisible = unread > 0;
        AutomationProperties.SetName(Bell, unread > 0 ? $"Notifications, {unread} unread" : "Notifications and privacy");
        if (Status == next) return;
        Status = next;
        StatusChanged?.Invoke(next);
    }
}
