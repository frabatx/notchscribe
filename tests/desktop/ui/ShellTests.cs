using System.Text.Json;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Interactivity;
using Avalonia.Styling;

namespace Notchscribe.Desktop;

internal static class ShellTests
{
    [System.Runtime.InteropServices.DllImport("StudioMenu")] static extern void studio_test_outside();

    sealed class SampleReview : IReviewService
    {
        public event Action<string, string, string>? Changed;
        public ReviewView.Choice? Saved;
        public bool FailSave;
        static string Json<T>(T value) => JsonSerializer.Serialize(value, JsonSerializerOptions.Web);
        public void Send(string action, string folder, string text)
        {
            switch (action)
            {
                case "list": Changed?.Invoke("", "provider", "Sample assistant"); break;
                case "transcribe": EmitState(folder, "ready"); break;
                case "draft": EmitState(folder, "writing"); break;
                case "routes":
                    EmitState(folder, "routes", Json(new ReviewView.ReviewCatalog("obsidian", "/Notes", "New",
                        "2026-01-03 - ", "Inbox", "Inbox", "", [], ["Work"], true)));
                    break;
                case "plan":
                    EmitState(folder, "planned", "Work/Atlas/Notes");
                    break;
                case "suggest":
                    EmitState(folder, "suggested", Json(new ReviewView.Proposal("Work", "Weekly demo", null)));
                    break;
                case "approve":
                    if (FailSave) { EmitState(folder, "saveFailed", "Unavailable"); break; }
                    Saved = JsonSerializer.Deserialize<ReviewView.Choice>(text, JsonSerializerOptions.Web)!;
                    EmitState(folder, "published", Json(new ReviewView.Receipt(Saved.Markdown, "Saved.md", [])));
                    break;
            }
        }
        public void EmitState(string folder, string state, string value = "") => Changed?.Invoke(folder, state, value);
    }

    internal static async Task Transcript()
    {
        using var sample = Sample();
        var rows = await DesktopCore.ReadTranscriptAsync(sample);
        if (rows.Length != 2 || rows[0].Name != "You" || rows[1].Timestamp != "1:02:03" || rows[1].Text != "Sì.")
            throw new Exception("Swift transcript contract failed");
        // The request and response must both fit through a pipe even when bigger than its buffer.
        var body = string.Concat(Enumerable.Repeat("**Guest** [00:01]\n: A longer sample line.\n", 5000));
        using var longCall = new MemoryStream(System.Text.Encoding.UTF8.GetBytes("## Transcript\n" + body));
        if ((await DesktopCore.ReadTranscriptAsync(longCall)).Length != 5000)
            throw new Exception("Incomplete transcript");
        Console.WriteLine("Passed transcript test");
    }

    internal static MemoryStream Sample() => new(System.Text.Encoding.UTF8.GetBytes(
        "## Transcript\r\n**Tu** [00:01]\r\n: Ready?\r\n**Guest** [1:02:03]\r\n: Sì.\r\n"));

    internal static void Placement()
    {
        int count = 0;
        foreach (var work in new[] { new PixelRect(0,33,1512,893), new PixelRect(-1920,-380,1920,1040),
                                      new PixelRect(1512,300,2560,1380),new PixelRect(0,0,1366,718) })
            foreach (double scale in new[] { 1, 1.25, 1.5, 2 })
                foreach (var x in new[] { work.X, work.Center.X, work.Right - 1 })
                    foreach (bool bottom in new[] { true, false })
                    {
                        var r = new Anchor(work, scale, x).Place(bottom);
                        int gap = (int)Math.Round(10 * scale);
                        if (r.X < work.X || r.Y < work.Y || r.Right > work.Right || r.Bottom > work.Bottom ||
                            (bottom && (r.Right != work.Right - gap || r.Bottom != work.Bottom - gap)) ||
                            (!bottom && r.Y != work.Y + (int)Math.Round(6 * scale)) ||
                            (!bottom && x == work.Center.X && Math.Abs(r.Center.X - x) > 1))
                            throw new Exception($"Placement {work} {r} {scale}");
                        count++;
                    }
        Console.WriteLine($"Passed {count} placement tests");
    }

    internal static async void Run(IClassicDesktopStyleApplicationLifetime desktop, PanelHost host, string path)
    {
        void Log(string message) => File.AppendAllText(path, message + Environment.NewLine);
        void Check(bool state, string text) { if (!state) throw new Exception(text); Log("OK " + text); }
        void Click(Button b) => b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        async Task Frame(bool bottom)
        {
            await Task.Delay(300);
            for (int i = 0; i < 30 && (host.Panel.Body.Bounds.Height <= 0 || !host.Window.IsActive ||
                Math.Abs(host.Panel.Viewport.Bounds.Height - host.Panel.Body.Bounds.Height) > 1); i++)
                await Task.Delay(70);
            var expected = host.Target.Place(bottom, host.ContentHeight);
            if (host.Target.Area.Height > 700 * host.Target.UnitsPerDip)
                Check(Math.Abs(host.Panel.Viewport.Bounds.Height - host.Panel.Body.Bounds.Height) <= 1, "height matches content");
            Log($"Panel {host.Panel.Bounds} Body {host.Panel.Body.Bounds} Viewport {host.Panel.Viewport.Bounds} DraftTab {host.Panel.DraftTab.Bounds}");
            Log($"expected={expected} actual={host.Window.Position} {host.Window.ClientSize} active={host.Window.IsActive}");
            if (host.MenuBar != null)
            {
                var data = new int[8];
                Mac.studio_test_frame(data);
                Log("Mac " + string.Join(" ", data));
                Check(data[4] == 1 && data[5] == 1 && data[6] == 1, "panel visible, Dock hidden, status button visible");
                Check(new PixelRect(data[0], data[1], data[2], data[3]) == expected, "native frame");
            }
            else Check(Math.Abs(host.Window.Position.X - expected.X) < 3 && Math.Abs(host.Window.Position.Y - expected.Y) < 3, "Windows frame");
        }
        try
        {
            Placement();
            var view = host.Panel;
            Application.Current!.RequestedThemeVariant = ThemeVariant.Dark;
            if (host.MenuBar != null)
            {
                Log("Material " + host.MenuBar.Material);
                Mac.studio_test_click();
            }
            else host.Open();
            await Frame(OperatingSystem.IsWindows());
            var recordHeight = host.ContentHeight;
            Log("Transparency " + host.Window.ActualTransparencyLevel);
            if (host.MenuBar != null)
            {
                Check(view.PreviewGlass.IsEnabled, "glass available");
                studio_test_outside();
                await Task.Delay(150);
                Check(!host.Window.IsVisible, "first outside click hides without focus change");
                Mac.studio_test_click();
                await Frame(false);
                Click(view.Recording.StartButton);
                Click(view.Recording.Pin);
                studio_test_outside();
                await Task.Delay(200);
                Check(host.Window.IsVisible, "only an explicit pin keeps the panel open");
                Click(view.Recording.Pin);
                studio_test_outside();
                await Task.Delay(200);
                Check(!host.Window.IsVisible && view.Recording.InCall.IsVisible, "outside click after unpin hides and preserves the call");
                Mac.studio_test_click();
                await Frame(false);
                Click(view.Recording.StopButton);
                Click(view.RecordTab);
                await Frame(false);
                var center = view.DraftTab.TranslatePoint(new Point(view.DraftTab.Bounds.Width / 2, view.DraftTab.Bounds.Height / 2), host.Window)!.Value;
                Log($"center {center}");
                Mac.studio_test_input((int)center.X, (int)center.Y);
                await Task.Delay(150);
                Check(view.Draft.IsVisible, "native click through glass");
            }
            else
            {
                Check(TrayIcon.GetIcons(Application.Current!)?.Count == 1, "tray registered");
                var other = new Window { Width = 120, Height = 80, ShowInTaskbar = false };
                other.Show();
                other.Activate();
                await Task.Delay(250);
                Check(!host.Window.IsVisible, "activating another window hides the tray panel");
                other.Close();
                host.Open();
                await Frame(true);
                Click(view.DraftTab);
            }
            await Frame(OperatingSystem.IsWindows());
            Click(view.TodayTab);
            await Frame(OperatingSystem.IsWindows());
            Check(host.ContentHeight < recordHeight, "Today fits its content");
            Click(view.DraftTab);
            await Task.Delay(250);
            Click(view.Draft.ChooseProject);
            view.Draft.ProjectName.Text = "Glass studio";
            if (host.MenuBar != null) Mac.studio_test_click(); else host.Hide();
            await Task.Delay(300);
            Check(!host.Window.IsVisible, "second click hides");
            if (host.MenuBar != null) Mac.studio_test_click(); else host.Open();
            await Frame(OperatingSystem.IsWindows());
            Check(view.Draft.IsVisible && view.Draft.ProjectName.Text == "Glass studio", "draft kept after reopening");
            Click(view.Settings);
            await Task.Delay(150);
            Click(view.PreviewPosition);
            await Frame(!OperatingSystem.IsWindows());
            if (view.PreviewGlass.IsEnabled)
            {
                Click(view.PreviewGlass);
                Check(view.Sheet.Classes.Contains("solid"), "solid");
                Click(view.PreviewGlass);
                Check(!view.Sheet.Classes.Contains("solid"), "glass");
            }
            else Check(view.Sheet.Classes.Contains("solid"), "solid fallback");
            Click(view.PreviewTheme);
            await Task.Delay(180);
            Check(view.ActualThemeVariant == ThemeVariant.Light, "appearance");
            Click(view.Settings);
            Click(view.Dismiss);
            await Task.Delay(200);
            Check(!host.Window.IsVisible, "close button hides");
            if (host.MenuBar != null)
            {
                Mac.studio_test_click();
                await Task.Delay(520);
                Mac.studio_test_input(-1, 0);
                await Task.Delay(160);
                Check(host.Window.IsVisible && !view.Draft.ProjectForm.IsVisible, "Esc closes editor");
                Mac.studio_test_input(-1, 0);
                await Task.Delay(160);
                Check(!host.Window.IsVisible, "Esc hides panel");
            }
            view.Select(0);
            var service = new SampleReview();
            view.AttachReview(service);
            var review = view.Review;
            review.AddMeeting("first", true);
            view.Select(1);
            host.Open();
            await Task.Delay(350);
            Check(review.IsVisible && review.Offer.IsVisible && !view.Draft.IsVisible, "recording ready for explicit review");
            Click(review.Generate);
            Check(review.Busy && !review.Offer.IsVisible, "one request per recording");
            service.EmitState("first", "draftFailed", "Offline");
            Check(!review.Busy && review.Offer.IsVisible, "retry without transcribing again");
            Click(review.Generate);
            review.AddMeeting("second", true);
            service.EmitState("first", "draft", "# Older");
            Check(!review.Note.IsVisible && !review.Busy, "late draft stays with its recording");
            Click(review.Generate);
            service.EmitState("second", "draft", "# New");
            await Task.Delay(350);
            Check(review.Editor.Text == "# New" && !review.Editor.IsReadOnly, "editable Markdown");
            review.Editor.Text = "# Edited";
            Click(view.RecordTab);
            Click(view.DraftTab);
            Check(review.Editor.Text == "# Edited", "edits survive navigation");
            Check(review.NoteTitle.Text == "New" && review.NotePath.Text == "Inbox", "draft title and inbox");
            review.NoteTitle.Text = "Launch plan";
            Click(review.Ask);
            Check(review.Disclosure.Text!.Contains("Sample assistant"), "routing disclosure");
            Click(review.Suggest);
            Check(review.NotePath.Text == "Work" && service.Saved == null, "suggestion does not save");
            Click(review.NewProject);
            review.ProjectName.Text = "Atlas";
            review.ProjectFolder.Text = "Work/Atlas";
            review.Keywords.Text = "Aurora";
            await Task.Delay(250);
            Check(review.Registration.IsVisible && !review.Approve.IsEnabled, "review project before approval");
            Click(review.PlanProject);
            Click(review.UndoProject);
            Check(review.NotePath.Text == "Work" && !review.NotePath.IsReadOnly, "undo restores chosen folder");
            Click(review.NewProject);
            review.ProjectName.Text = "Atlas";
            review.ProjectFolder.Text = "Work/Atlas";
            review.Keywords.Text = "Aurora";
            Click(review.PlanProject);
            await Task.Delay(250);
            Check(review.NotePath.Text == "Work/Atlas/Notes" && review.NotePath.IsReadOnly &&
                review.Destination.Text!.Contains("Launch plan.md") && review.Approve.IsEnabled, "resolved project destination");
            service.FailSave = true;
            Click(review.Approve);
            Check(review.Editor.Text == "# Edited" && review.NoteTitle.Text == "Launch plan" &&
                review.NotePath.Text == "Work/Atlas/Notes", "failed save retains form");
            service.FailSave = false;
            Click(review.Approve);
            Check(service.Saved is { Markdown: "# Edited", Title: "Launch plan", Project.Keywords: "Aurora" } &&
                review.Editor.IsReadOnly && !review.Approve.IsVisible && review.Destination.Text == "Saved.md",
                "save reviewed note once");
            Log("PASS");
            host.Quit();
        }
        catch (Exception ex) { Log(ex.ToString()); desktop.Shutdown(1); }
    }
}
