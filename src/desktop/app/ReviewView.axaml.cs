using Avalonia.Controls;
using Avalonia.Threading;

namespace Notchscribe.Desktop;

internal interface IReviewService
{
    bool CanGenerate => true;
    bool SupportsOfflineRetry => false;
    event Action<string, string, string> Changed;
    void Send(string action, string folder, string text = "");
}

public partial class ReviewView : UserControl
{
    readonly List<string> meetings = [];
    readonly Dictionary<string, string> captureNotices = [];
    readonly HashSet<string> pending = [];
    readonly Dictionary<string, (string State, string Message)> results = [];
    readonly Dictionary<string, string> edits = [];
    IReviewService? service;
    string current = "";
    string provider = "";
    internal string CurrentFolder => current;
    internal bool EnabledForDevice => service != null;
    internal bool Busy => pending.Count > 0;
    internal bool HasDraft => results.Values.Any(r => r.State is "draft" or "saveFailed");
    internal event Action? NoteSaved;
    internal event Action? StatusChanged;
    internal event Action<string>? Notification;
    internal event Action? Idle;
    internal event Action<string>? OpenTranscript;

    public ReviewView()
    {
        InitializeComponent();
        Choose.Click += (_, _) => Choices.Show(Choose, meetings.Select(path =>
            (Label(path), (Action)(() => SelectMeeting(path)))));
        Earlier.Click += (_, _) => BrowseEarlier();
        Folder.Click += (_, _) => service?.Send("reveal", current);
        ShowSaved.Click += (_, _) => service?.Send("revealNote", current);
        Read.Click += (_, _) => OpenTranscript?.Invoke(Path.Combine(current, "transcript.md"));
        Retry.Click += (_, _) => Request("transcribe", service?.SupportsOfflineRetry == true ? "manual" : "");
        Generate.Click += (_, _) => Request("draft");
        SetUpRouting();
        SetUpTasks();
    }

    internal void Attach(IReviewService device)
    {
        service = device;
        service.Changed += Receive;
        device.Send("list", "");
    }

    static string Label(string folder) =>
        DateTime.TryParseExact(Path.GetFileName(folder), "yyyy-MM-dd HH-mm-ss", null,
            System.Globalization.DateTimeStyles.None, out var time)
        ? time.ToString("dd MMM yyyy  ·  HH:mm:ss") : Path.GetFileName(folder);

    internal void ChangeFolder()
    {
        current = "";
        meetings.Clear(); captureNotices.Clear(); results.Clear(); edits.Clear();
        routes.Clear(); receipts.Clear(); autoDraft.Clear();
        DateLabel.Text = "No recordings yet";
        Choose.IsEnabled = Folder.IsEnabled = CaptureNotice.IsVisible = false;
        Render("none", "Start a recording to see the transcript here.");
        service?.Send("list", "");
    }

    readonly HashSet<string> autoDraft = [];
    internal void AddMeeting(string folder, bool transcribe, string notice = "", bool draft = false)
    {
        if (draft && transcribe) autoDraft.Add(folder);
        if (notice.Length > 0) captureNotices[folder] = notice;
        meetings.Remove(folder);
        meetings.Insert(0, folder);
        SelectMeeting(folder, start: transcribe);
    }

    void SelectMeeting(string folder, bool start = false)
    {
        FlushEdits();
        CaptureForm();
        if (Note.IsVisible && !Editor.IsReadOnly) edits[current] = Editor.Text ?? "";
        current = folder;
        CaptureNotice.Text = captureNotices.GetValueOrDefault(folder);
        CaptureNotice.IsVisible = !string.IsNullOrEmpty(CaptureNotice.Text);
        DateLabel.Text = Label(folder);
        Choose.IsEnabled = meetings.Count > 1;
        Folder.IsEnabled = true;
        if (start) Request("transcribe");
        else if (results.TryGetValue(folder, out var saved)) Render(saved.State, saved.Message);
        else
        {
            Render("loading", "");
            service?.Send("load", folder);
        }
    }

    void Request(string action, string text = "")
    {
        if (!pending.Add(current)) return;
        var state = action switch { "draft" => "writing", "approve" => "saving", _ => "transcribing" };
        if (state == "saving") edits[current] = Editor.Text ?? "";
        results[current] = (state, "");
        StatusChanged?.Invoke();
        Render(state, "");
        service!.Send(action, current, text);
    }

    void Receive(string folder, string state, string message)
    {
        if (state is "taskPrepared" or "boardChecked" or "taskFailed" or "people" or "peopleFailed" or "clipPlaying" or "clipEnded") return;
        if (state == "speakerNamed")
        {
            var change = Decode<Dictionary<string, string>>(message);
            ReplaceSpeaker(folder, change["old"], change["name"]);
            return;
        }
        if (state == "provider")
        {
            provider = message;
            Provider.Text = message;
            if (results.TryGetValue(current, out var item))
            {
                if (item.State is "ready" or "draftFailed") Render(item.State, item.Message);
                else if (Routing.IsVisible && routes.TryGetValue(current, out var route))
                {
                    CaptureForm();
                    route.Asking = false;
                    RenderRouting();
                }
            }
            return;
        }
        if (state == "meeting")
        {
            if (!meetings.Contains(folder)) meetings.Add(folder);
            if (current == "") SelectMeeting(folder);
            Choose.IsEnabled = meetings.Count > 1;
            return;
        }
        bool finished = state is not ("transcribing" or "writing") && pending.Remove(folder);
        if (finished && autoDraft.Remove(folder) && state == "ready" && service?.CanGenerate == true)
        {
            pending.Add(folder);
            results[folder] = ("writing", "");
            if (current == folder) Render("writing", "");
            service.Send("draft", folder);
            return;
        }
        if (state is "routes" or "taskChoices" or "planned" or "suggested" or "routeFailed")
        {
            ReceiveRoute(folder, state, message);
            StatusChanged?.Invoke();
            if (finished && !Busy) Idle?.Invoke();
            return;
        }
        if (state == "published")
        {
            receipts[folder] = Decode<Receipt>(message);
            message = receipts[folder].Markdown;
            state = "approved";
        }
        results[folder] = (state, message);
        if (state == "approved")
        {
            ClearRecovery(folder);
            edits.Remove(folder);
            routes.Remove(folder);
            if (finished) NoteSaved?.Invoke();
        }
        if (folder == current) Render(state, message);
        if (finished)
        {
            var notice = state switch
            {
                "draft" => "Meeting note ready for review.",
                "ready" => "Transcript ready to read.",
                "approved" => "Meeting note saved.",
                "saveFailed" => "Could not save the note. Review your draft.",
                "draftFailed" => "Could not generate the note. Check the assistant.",
                "transcriptFailed" => "Transcription failed. Open the recording to retry.",
                "empty" => "No speech found in the recording.",
                _ => null
            };
            if (notice != null) Notification?.Invoke(notice);
        }
        StatusChanged?.Invoke();
        if (finished && !Busy) Idle?.Invoke();
    }

    void ReplaceSpeaker(string folder, string previous, string name)
    {
        if (!results.TryGetValue(folder, out var saved) || saved.State is not ("draft" or "saveFailed")) return;
        var pattern = new System.Text.RegularExpressions.Regex(
            @"(?<![\p{L}\d])" + System.Text.RegularExpressions.Regex.Escape(previous) + @"(?![\p{L}\d])");
        string Replace(string value) => pattern.Replace(value, _ => name);
        if (folder == current)
        {
            Editor.Text = Replace(Editor.Text ?? "");
            NoteTitle.Text = Replace(NoteTitle.Text ?? "");
            CaptureForm();
            edits[folder] = Editor.Text ?? "";
        }
        else
        {
            if (edits.TryGetValue(folder, out var edit)) edits[folder] = Replace(edit);
            if (routes.TryGetValue(folder, out var route)) route.Title = Replace(route.Title);
        }
        if (routes.TryGetValue(folder, out var item))
        {
            foreach (var row in item.Tasks.Adds)
            {
                var value = row.Value;
                row.Value = value with { Title = Replace(value.Title), Person = Replace(value.Person ?? ""),
                    Quote = Replace(value.Quote ?? "") };
            }
            if (folder == current) RenderTasks(item);
        }
        if (saved.State == "draft") results[folder] = ("draft", Replace(saved.Message));
    }

    void Render(string state, string message)
    {
        bool approved = state == "approved";
        var saved = receipts.GetValueOrDefault(current);
        Note.IsVisible = state is "draft" or "saving" or "saveFailed" or "approved";
        Heading.Text = approved ? "Saved note" : Note.IsVisible ? "Review draft" : "Final transcript";
        Read.IsVisible = Note.IsVisible || state is "ready" or "draftFailed" or "writing" or "empty";
        Retry.IsVisible = state is "waiting" or "transcriptFailed";
        Retry.Content = state == "waiting" ? "Transcribe" : "Retry transcription";
        Offer.IsVisible = service?.CanGenerate == true && state is ("ready" or "draftFailed");
        Generate.Content = state == "ready" ? "Generate note" : "Retry note";
        Provider.Text = provider;
        Progress.IsVisible = pending.Contains(current);
        Status.Text = state switch
        {
            "loading" => "Opening recording…",
            "waiting" => "Audio saved. Start the final transcript on this device.",
            "transcribing" when service?.SupportsOfflineRetry == true => "Transcribing locally… You can close the panel.",
            "transcribing" => "Transcribing locally… You can close the panel. The first run may download speech models.",
            "empty" => "No speech found. Check the audio in the recording folder.",
            "ready" when service?.CanGenerate == false => "Transcript ready. Choose an assistant in Settings to generate a note.",
            "ready" => "Ready to read. You can also generate a note for review.",
            "writing" => $"Preparing a draft with {provider}…",
            "draft" => "Title replaces the first # heading when you save.",
            "saving" => "Saving your note…",
            "saveFailed" => "Your draft and edits are still here.",
            "approved" when saved != null => saved.Problems.Length == 0 ? "Saved." : "Saved. " + string.Join(" ", saved.Problems),
            "approved" => "Saved in the recording folder.",
            _ => message
        };
        if (!Note.IsVisible) return;
        SaveError.IsVisible = state == "saveFailed";
        SaveError.Text = SaveError.IsVisible ? "Not saved. " + message : "";
        Editor.IsEnabled = true;
        Editor.IsReadOnly = approved;
        Editor.Text = edits.GetValueOrDefault(current, message);
        Approve.IsVisible = !approved;
        ShowSaved.IsVisible = approved;
        Routing.IsVisible = !approved;
        TaskSection.IsVisible = !approved;
        if (approved)
        {
            Destination.Text = saved?.Location ?? "note.md";
            ToolTip.SetTip(Destination, Destination.Text);
        }
        else
        {
            RenderRouting();
            if (state == "saving") Approve.Content = "Saving…";
            if (state == "saveFailed")
                Dispatcher.UIThread.Post(() =>
                {
                    if (IsVisible && SaveError.IsVisible) SaveRow.BringIntoView();
                }, DispatcherPriority.Background);
        }
    }
}
