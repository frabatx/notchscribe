using System.Text.Json;
using Avalonia;
using Avalonia.VisualTree;
using Avalonia.Media.Imaging;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Interactivity;
using Avalonia.Styling;

namespace Notchscribe.Desktop;

internal static partial class ShellTests
{
    [System.Runtime.InteropServices.DllImport("StudioMenu")] static extern void studio_test_outside();

    sealed class SampleReview : IReviewService
    {
        public event Action<string, string, string>? Changed;
        public ReviewView.Choice? Saved;
        public bool DeferSave;
        public string? Database;
        public bool Offline;
        public int SaveRequests;
        public string LastPeople = "";
        public static readonly BoardView.Item Entry = new("TASK-1", "Confirm launch", "To Do", ["Host"], ["atlas"],
            "2026-01-03", null, null, null, [], [], "Notes");
        static string Json<T>(T value) => JsonSerializer.Serialize(value, JsonSerializerOptions.Web);
        public void Send(string action, string folder, string text)
        {
            switch (action)
            {
                case "list": Changed?.Invoke("", "provider", "Sample assistant"); break;
                case "checkTasks":
                    EmitState(folder, "boardChecked", Json(new[] { new BoardView.Suggestion(Entry, "Accepted", "In the approved plan") }));
                    break;
                case "quickTask":
                    EmitState(folder, "taskPrepared", Json(new BoardView.Proposal(Entry, ["Check the date"])));
                    break;
                case "peopleList":
                case "peopleForget":
                case "peopleRename":
                case "peopleName":
                    LastPeople = action;
                    EmitState(folder, "people", Json(new LibraryView.Snapshot(
                        [new("Host", 2, 3.2, []), new("Guest", 1, 1, [])],
                        [new("demo-1", "Voice 1 · Mic", "We have a plan.", null, 2, 1.5, true, true, true)], "")));
                    break;
                case "tasks":
                    EmitState(folder, "taskChoices", Json(new ReviewView.Actions(
                        [new("Book room", "You", null, "We need a room")], [new(Entry, "Confirmed")], "atlas")));
                    break;
                case "transcribe": EmitState(folder, "ready"); break;
                case "draft": EmitState(folder, "writing"); break;
                case "routes":
                    if (Offline) { EmitState(folder, "routeFailed", "Offline"); break; }
                    EmitState(folder, "routes", Json(Database != null ?
                        new ReviewView.ReviewCatalog("notion", "Calls", "New", "", "", "", "", [], [], false, Database) :
                        new ReviewView.ReviewCatalog("obsidian", "/Notes", "New",
                            "2026-01-03 - ", "Inbox", "Inbox", "", [], ["Work"], true)));
                    break;
                case "plan":
                    EmitState(folder, "planned", "Work/Atlas/Notes");
                    break;
                case "suggest":
                    EmitState(folder, "suggested", Json(new ReviewView.Proposal("Work", "Weekly demo", null)));
                    break;
                case "approve":
                    SaveRequests++;
                    if (DeferSave) break;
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

    internal static void Updates()
    {
        var hash = new string('a', 64);
        string Windows(string version) => $"Notchscribe-Desktop-{version}-win-x64-Setup.exe";
        object Release(string tag, string name, bool draft = false, string? digest = null) =>
            new { tag_name = tag, draft, prerelease = false, assets = new[] { new { name, digest = digest ?? "sha256:" + hash } } };
        var releases = JsonSerializer.SerializeToElement(new[]
        {
            Release("v1.1.4", "notchscribe-1.1.4-arm64.dmg"),
            Release("v1.1.3", Windows("1.0.1")),
            Release("v1.1.2", Windows("1.0.2"), draft: true),
            Release("desktop-v1.0.2", Windows("1.0.9")),
            Release("unrelated", Windows("3.0.0")),
            Release("desktop-v1.0.0", Windows("1.0.0"))
        });
        var old = new Version(1, 0, 0, 0);
        var update = DesktopUpdates.SelectUpdate(releases, old, false);
        if (update is not { } hit || hit.Name != Windows("1.0.1") || hit.Hash != hash ||
            hit.Url.AbsolutePath != $"/frabatx/notchscribe/releases/download/v1.1.3/{hit.Name}" ||
            DesktopUpdates.SelectUpdate(releases, new Version(1, 0, 1, 0), false) != null ||
            DesktopUpdates.SelectUpdate(releases, old, true) != null)
            throw new Exception("Shared release mixed platforms or versions");
        string Mac(string version) => $"Notchscribe-Desktop-{version}-mac-arm64.dmg";
        var beta = JsonSerializer.SerializeToElement(new[] { "1.2.0", "1.2.1" }.Select(version => new
        {
            tag_name = "v" + version, draft = false, prerelease = true,
            assets = new[] { Windows(version), Mac(version), "notchscribe-source.zip", "SHA256SUMS" }
                .Select(name => new { name, digest = "sha256:" + hash })
        }));
        var previous = new Version(1, 2, 0, 0);
        var current = new Version(1, 2, 1, 0);
        foreach (bool mac in new[] { false, true })
        {
            var name = mac ? Mac("1.2.1") : Windows("1.2.1");
            if (DesktopUpdates.SelectUpdate(beta, previous, mac, includeBeta: true) is not { } installer ||
                installer.Name != name || installer.Hash != hash ||
                installer.Url.AbsolutePath != $"/frabatx/notchscribe/releases/download/v1.2.1/{name}" ||
                DesktopUpdates.SelectUpdate(beta, current, mac, includeBeta: true) != null ||
                DesktopUpdates.SelectUpdate(beta, previous, mac) != null)
                throw new Exception("Desktop beta must offer only the newer installer for this platform");
        }
        var dedicated = JsonSerializer.SerializeToElement(new[] { Release("desktop-v1.0.2", Windows("1.0.2")) });
        if (DesktopUpdates.SelectUpdate(dedicated, old, false)?.Name != Windows("1.0.2"))
            throw new Exception("Desktop release missing");
        StabilityChecks().GetAwaiter().GetResult();
        var invalid = JsonSerializer.SerializeToElement(new[] { Release("v1.1.3", Windows("1.0.1"), digest: "sha256:bad") });
        try { DesktopUpdates.SelectUpdate(invalid, old, false); }
        catch (InvalidOperationException) { return; }
        throw new Exception("Invalid release checksum accepted");
    }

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
        async Task Snapshot(string name)
        {
            await Task.Delay(350);
            var view = host.Panel;
            if (view.Bounds.Width < 300 || view.Bounds.Height < 100) throw new Exception("Panel missing");
            var directory = Path.GetDirectoryName(Path.GetFullPath(path))!;
            using var image = new RenderTargetBitmap(new PixelSize((int)view.Bounds.Width, (int)view.Bounds.Height));
            image.Render(view);
            image.Save(Path.Combine(directory, name + ".png"), PngBitmapEncoderOptions.Default);
        }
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
            if (Environment.GetEnvironmentVariable("NOTCHSCRIBE_TEST_ONLY_BOARD") == "1")
            {
                host.Panel.LiveBoard = true;
                await KanbanTests.Run(host, path, Check);
                Log("PASS");
                host.Quit();
                return;
            }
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
            Check(!view.NoticeBadge.IsVisible && view.Status.Icon == Indicator.Idle, "no invented notifications");
            if (host.MenuBar != null)
            {
                Check(host.GlassAvailable, "glass available");
                studio_test_outside();
                await Task.Delay(150);
                Check(!host.Window.IsVisible, "first outside click hides without focus change");
                Mac.studio_test_click();
                await Frame(false);
                Click(view.Recording.StartButton);
                await Task.Delay(200);
                Check(Mac.studio_test_status(0) == (int)Indicator.Recording, "menu bar microphone and untinted timer");
                Click(view.Pin);
                studio_test_outside();
                await Task.Delay(200);
                Check(host.Window.IsVisible, "only an explicit pin keeps the panel open");
                Click(view.Pin);
                studio_test_outside();
                await Task.Delay(200);
                Check(!host.Window.IsVisible && view.Recording.InCall.IsVisible, "outside click after unpin hides and preserves the call");
                var previous = view.Elapsed.Text;
                Mac.studio_test_status(1);
                await Task.Delay(1150);
                Check(!host.Window.IsVisible && view.Recording.Muted && Mac.studio_test_status(0) == (int)Indicator.Muted &&
                    view.Elapsed.Text != previous, "menu microphone click mutes, clock continues when hidden");
                Mac.studio_test_status(2);
                await Frame(false);
                Check(view.Recording.Muted && view.LiveHeader.IsVisible, "timer opens panel without unmuting");
                Click(view.MuteButton);
                Check(Mac.studio_test_status(0) == (int)Indicator.Recording, "header unmutes menu microphone");
                Click(view.Recording.StopButton);
                Check(Mac.studio_test_status(0) == (int)Indicator.Idle, "stop clears timer");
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
                var tray = TrayIcon.GetIcons(Application.Current!)!.Single();
                var mic = tray.Menu!.Items.OfType<NativeMenuItem>().Single(i => i.Header == "Mute microphone");
                Click(view.Recording.StartButton);
                Check(mic.IsVisible && tray.ToolTipText!.Contains(view.Elapsed.Text!), "tray timer and microphone action");
                Click(view.MuteButton);
                Check(mic.Header == "Unmute microphone" && tray.ToolTipText!.Contains("Mic off"), "tray reflects mute");
                Click(view.Recording.StopButton);
                Click(view.RecordTab);
                Check(!mic.IsVisible && !view.LiveHeader.IsVisible, "stop hides microphone action");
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
            await Task.Delay(300);
            var dialog = host.PreferencesWindow!;
            Check(dialog.IsVisible && !host.Window.IsVisible, "dedicated settings window");
            for (int i = 0; i < SettingsWindow.Pages.Length; i++)
            {
                dialog.Navigation.SelectedIndex = i;
                Check(dialog.Heading.Text == SettingsWindow.Pages[i], "settings " + SettingsWindow.Pages[i]);
            }
            dialog.Navigation.SelectedIndex = SettingsWindow.Pages.Length;
            Check(dialog.Index == 7, "setup guide");
            dialog.Select(0);
            dialog.NameField.Text = "Meeting host";
            dialog.AtBottom.IsChecked = !OperatingSystem.IsWindows();
            dialog.Glass.IsChecked = false;
            dialog.Draft.Theme = "Light";
            dialog.Draft.PanelTextSize = 11;
            Click(dialog.Save);
            await Frame(!OperatingSystem.IsWindows());
            Check(view.Sheet.Classes.Contains("solid") && view.ActualThemeVariant == ThemeVariant.Light, "appearance");
            Check(view.Draft.ProjectName.Text == "Glass studio", "draft kept after settings");
            Check(view.FontSize == 11 && view.Draft.ProjectName.FontSize == 11, "apply panel size on save");
            Click(view.Settings);
            await Task.Delay(200);
            dialog = host.PreferencesWindow!;
            Check(dialog.NameField.Text == "Meeting host", "saved preferences survive reopening");
            Check(dialog.Draft.PanelTextSize == 11, "saved panel size survives reopening");
            dialog.Draft.PanelTextSize = 14;
            dialog.NameField.Text = "Cancelled edit";
            Click(dialog.Cancel);
            await Frame(!OperatingSystem.IsWindows());
            Click(view.Settings);
            await Task.Delay(250);
            dialog = host.PreferencesWindow!;
            Check(dialog.NameField.Text == "Meeting host", "cancel discards unsaved edits");
            Check(view.FontSize == 11 && dialog.Draft.PanelTextSize == 11, "cancel preserves panel size");
            dialog.Draft.PanelTextSize = 12;
            dialog.Glass.IsChecked = true;
            Click(dialog.Save);
            await Frame(!OperatingSystem.IsWindows());
            Check(view.Sheet.Classes.Contains("solid") != host.GlassAvailable, "material");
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
            await TestDraftRecovery(Check);
            var service = new SampleReview();
            view.AttachReview(service);
            var review = view.Review;
            review.AddMeeting("auto", true, draft: true);
            Check(review.Busy && review.Status.Text!.StartsWith("Preparing"), "automatic draft after successful transcript");
            service.EmitState("auto", "draftFailed", "Offline");
            Check(!review.Busy, "automatic draft can be retried");
            review.AddMeeting("first", true);
            view.Select(1);
            host.Open();
            await Task.Delay(350);
            Check(review.IsVisible && review.Offer.IsVisible && !view.Draft.IsVisible, "recording ready for explicit review");
            Check(view.NoticeBadge.IsVisible && view.Status.Icon == Indicator.Notice, "transcript sets unread notification");
            Click(view.Bell);
            Check(view.Notice.IsVisible && !view.NoticeBadge.IsVisible && view.Status.Unread == 0 &&
                view.NoticeText.Text!.Contains("Transcript ready"), "reading notifications clears the badge");
            Click(view.Bell);
            Click(review.Generate);
            Check(view.Status.Icon == Indicator.Working, "assistant progress in status icon");
            Check(review.Busy && !review.Offer.IsVisible, "one request per recording");
            service.EmitState("first", "draftFailed", "Offline");
            Check(!review.Busy && review.Offer.IsVisible, "retry without transcribing again");
            Click(review.Generate);
            review.AddMeeting("second", true);
            service.EmitState("first", "draft", "# Older");
            Check(!review.Note.IsVisible && !review.Busy, "late draft stays with its recording");
            Check(view.Status.Icon == Indicator.Draft, "pending draft stays visible in status icon");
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
            Click(review.ToggleTasks);
            Click(review.FindTasks);
            Check(review.TaskCount.Text == "No tasks selected" && service.Saved == null, "no implicit board edits");
            var boxes = review.TaskRows.GetVisualDescendants().OfType<CheckBox>().ToList();
            Check(boxes.Count == 2 && boxes.All(box => box.IsChecked == false), "new tasks and closures require approval");
            boxes[1].IsChecked = true;
            await Snapshot("actions");
            Click(view.PeopleTab);
            await Snapshot("library");
            var library = view.Library;
            Check(library.IsVisible && !view.People.IsVisible && library.Rows.Children.Count == 3, "real library view with anonymous group");
            Button VoiceButton(string text) => library.Rows.GetVisualDescendants().OfType<Button>().First(b => b.Content as string == text);
            Click(VoiceButton("Name"));
            Check(library.Editor.IsVisible && library.AllCalls.IsVisible && library.AllCalls.IsChecked == false, "name current recording by default");
            Click(library.Cancel);
            Click(VoiceButton("Forget"));
            Check(service.LastPeople == "peopleList" && library.Editor.IsVisible, "forget requires confirmation");
            Click(library.Cancel);
            Click(VoiceButton("Rename"));
            library.PersonName.Text = "Guest";
            await Task.Delay(100);
            Check((string?)library.Confirm.Content == "Merge", "renaming to existing person warns about merge");
            Click(library.Cancel);
            Click(view.DraftTab);
            review.Editor.Text = "# Voice 1 and Voice 10";
            service.EmitState("second", "speakerNamed", JsonSerializer.Serialize(new { old = "Voice 1", name = "Host" }));
            Check(review.Editor.Text == "# Host and Voice 10", "speaker correction keeps other voices intact");
            review.Editor.Text = "# Edited";
            service.DeferSave = true;
            Click(review.Approve);
            Check(review.Busy && review.Note.IsVisible && !review.Approve.IsEnabled &&
                review.Approve.Content as string == "Saving…", "pending save remains visible");
            Click(review.Approve);
            Check(service.SaveRequests == 1, "no duplicate save while waiting");
            service.EmitState("second", "saveFailed", "Unavailable");
            Check(review.Editor.Text == "# Edited" && review.NoteTitle.Text == "Launch plan" &&
                review.NotePath.Text == "Work/Atlas/Notes", "failed save retains form");
            Check(review.SaveError.IsVisible && review.SaveError.Text == "Not saved. Unavailable" &&
                review.Approve.IsEnabled, "failure shown beside Save with retry available");
            service.DeferSave = false;
            Click(review.Approve);
            Check(service.Saved is { Markdown: "# Edited", Title: "Launch plan", Project.Keywords: "Aurora" } &&
                review.Editor.IsReadOnly && !review.SaveError.IsVisible && !review.Approve.IsVisible && review.Destination.Text == "Saved.md",
                "save reviewed note once");
            Check(service.Saved?.Actions is { Tasks.Length: 1, Closes.Length: 0 }, "only selected task reaches approval");
            var board = view.Board;
            view.LiveBoard = true;
            BoardView.Request? request = null;
            board.Session.Send = input =>
            {
                request = input;
                return Task.FromResult(new BoardView.Data([SampleReview.Entry], "Host", ["Host"], new() { ["atlas"] = "Atlas" }, null));
            };
            Click(view.TodayTab);
            Check(board.IsVisible && board.Sections.Children.Count == 1 && request?.Action == "list", "board uses local service");
            await Snapshot("board");
            Click(board.CheckBoard);
            Check(board.CheckPanel.IsVisible && request?.Action == "list", "board review needs a separate request");
            Click(board.CheckNow);
            Check(board.Proposals.Children.Count == 1 && request?.Action == "list", "board check makes suggestions only");
            Click(board.Proposals.GetVisualDescendants().OfType<Button>().First(button => button.Content as string == "Keep open"));
            Check(board.Proposals.Children.Count == 0 && request?.Action == "list", "declined suggestion leaves task untouched");
            Click(board.New);
            await Snapshot("editor");
            board.TaskTitle.Text = "Confirm launch tomorrow";
            Click(board.Ask);
            Check(board.TaskTitle.Text == SampleReview.Entry.Title && request?.Action == "list", "task assistant proposes without saving");
            Click(board.Save);
            Check(request?.Action == "add" && request.Edit?.Labels.First() == "atlas", "create task on save");
            board.EditTask(SampleReview.Entry);
            board.TaskTitle.Text = "Updated";
            Click(board.Save);
            Check(request?.Action == "save" && request.Original?.Title == "Confirm launch" && request.Edit?.Title == "Updated",
                  "edit carries original for conflict detection");
            await WindowsRecordingTests.Panel(host.Window, Check);
#if WINDOWS
            // Only exercise the synthetic surface. Never read a desktop or an
            // arbitrary open window, even on a developer machine.
            if (Windows.Graphics.Capture.GraphicsCaptureSession.IsSupported())
            {
                var test = new Window
                {
                    Width = 360, Height = 240, Title = "Capture test",
                    Background = Avalonia.Media.Brushes.CornflowerBlue, ShowInTaskbar = false
                };
                test.Show();
                try
                {
                    await Task.Delay(350);
                    using var capture = new WindowsWindowCapture(test.TryGetPlatformHandle()!.Handle);
                    using var pixels = SkiaSharp.SKBitmap.Decode(await capture.Read());
                    var center = pixels.GetPixel(pixels.Width / 2, pixels.Height / 2);
                    Check(center.Blue > 175 && center.Red < 150, "Windows Graphics Capture reads the synthetic window");
                }
                finally { test.Close(); }
            }
            else Log("SKIP Windows Graphics Capture is unavailable");
#endif
            await KanbanTests.Run(host, path, Check);
            Log("PASS");
            host.Quit();
        }
        catch (Exception ex) { Log(ex.ToString()); desktop.Shutdown(1); }
    }
}
