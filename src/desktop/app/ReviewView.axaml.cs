using Avalonia.Controls;

namespace Notchscribe.Desktop;

internal interface IReviewService
{
    event Action<string, string, string> Changed;
    void Send(string action, string folder, string text = "");
}

public partial class ReviewView : UserControl
{
    readonly List<string> meetings = [];
    readonly HashSet<string> pending = [];
    readonly Dictionary<string, (string State, string Message)> results = [];
    readonly Dictionary<string, string> edits = [];
    IReviewService? service;
    string current = "";
    string provider = "";
    internal bool EnabledForDevice => service != null;
    internal bool Busy => pending.Count > 0;
    internal event Action? Idle;
    internal event Action<string>? OpenTranscript;

    public ReviewView()
    {
        InitializeComponent();
        Choose.Click += (_, _) => Choices.Show(Choose, meetings.Select(path =>
            (Label(path), (Action)(() => SelectMeeting(path)))));
        Folder.Click += (_, _) => service?.Send("reveal", current);
        Read.Click += (_, _) => OpenTranscript?.Invoke(Path.Combine(current, "transcript.md"));
        Retry.Click += (_, _) => Request("transcribe");
        Generate.Click += (_, _) => Request("draft");
        Approve.Click += (_, _) => Request("approve", Editor.Text ?? "");
        Editor.TextChanged += (_, _) => Approve.IsEnabled = !string.IsNullOrWhiteSpace(Editor.Text);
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

    internal void AddMeeting(string folder, bool complete)
    {
        meetings.Remove(folder);
        meetings.Insert(0, folder);
        SelectMeeting(folder, start: complete);
    }

    void SelectMeeting(string folder, bool start = false)
    {
        if (Note.IsVisible && !Editor.IsReadOnly) edits[current] = Editor.Text ?? "";
        current = folder;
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
        if (state == "saving") edits[current] = text;
        results[current] = (state, "");
        Render(state, "");
        service!.Send(action, current, text);
    }

    void Receive(string folder, string state, string message)
    {
        if (state == "provider") { provider = message; return; }
        if (state == "meeting")
        {
            if (!meetings.Contains(folder)) meetings.Add(folder);
            if (current == "") SelectMeeting(folder);
            Choose.IsEnabled = meetings.Count > 1;
            return;
        }
        bool finished = state is not ("transcribing" or "writing") && pending.Remove(folder);
        results[folder] = (state, message);
        if (state == "approved") edits.Remove(folder);
        if (folder == current) Render(state, message);
        if (finished && !Busy) Idle?.Invoke();
    }

    void Render(string state, string message)
    {
        bool approved = state == "approved";
        Note.IsVisible = state is "draft" or "saveFailed" or "approved";
        Heading.Text = approved ? "Saved note" : Note.IsVisible ? "Review draft" : "Final transcript";
        Read.IsVisible = Note.IsVisible || state is "ready" or "draftFailed" or "writing" or "empty";
        Retry.IsVisible = state is "waiting" or "transcriptFailed";
        Retry.Content = state == "waiting" ? "Transcribe" : "Retry transcription";
        Offer.IsVisible = state is "ready" or "draftFailed";
        Generate.Content = state == "ready" ? "Generate note" : "Retry note";
        Provider.Text = provider;
        Progress.IsVisible = pending.Contains(current);
        Status.Text = state switch
        {
            "loading" => "Opening recording…",
            "waiting" => "Audio saved. Start the final transcript on this device.",
            "transcribing" => "Transcribing locally… You can close the panel. The first run may download speech models.",
            "empty" => "No speech found. Check the audio in the recording folder.",
            "ready" => "Ready to read. You can also generate a note for review.",
            "writing" => $"Preparing a draft with {provider}…",
            "draft" => "Check names, decisions and action items before saving.",
            "saving" => "Saving your note…",
            "approved" => "Saved in the recording folder.",
            _ => message
        };
        if (!Note.IsVisible) return;
        Editor.IsReadOnly = approved;
        Editor.Text = edits.GetValueOrDefault(current, message);
        Approve.IsVisible = !approved;
        Destination.Text = approved ? "note.md" : "Save edits to note.md before quitting.";
    }
}
