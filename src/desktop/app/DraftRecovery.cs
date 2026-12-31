using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Threading;

namespace Notchscribe.Desktop;

public partial class ReviewView
{
    // Do not store credentials, the project catalog, or authority to publish changes.
    // The fingerprint ties edits to one specific version of a generated note.
    internal sealed record DraftEdits(string Source, string Markdown, string Title, string Path,
        string Mode, string Root, string Wish, ProjectInput? Project, Actions Suggestions, string? DatabaseID);

    internal sealed class DraftStore(string directory)
    {
        internal static string Hash(string value) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(value)));
        string FileFor(string folder) => System.IO.Path.Combine(directory, Hash(folder) + ".json");

        internal void Save(string folder, DraftEdits value) => LocalState.Write(FileFor(folder), value);
        internal DraftEdits? Read(string folder, string source)
        {
            var file = new FileInfo(FileFor(folder));
            if (!file.Exists) return null;
            if (file.LinkTarget != null || file.Length > 16 * 1024 * 1024) throw new InvalidDataException();
            var data = JsonSerializer.Deserialize<DraftEdits>(File.ReadAllBytes(file.FullName), JsonSerializerOptions.Web);
            if (data == null || data.Markdown == null || data.Title == null || data.Path == null ||
                data.Suggestions?.Tasks == null || data.Suggestions.Closes == null ||
                data.Suggestions.Tasks.Any(t => t?.Title == null) ||
                data.Suggestions.Closes.Any(c => c?.Original?.Title == null)) throw new InvalidDataException();
            return data.Source == source ? data : null;
        }
        internal void Clear(string folder)
        {
            var path = FileFor(folder);
            if (File.Exists(path)) File.Delete(path);
        }
    }

    DraftStore? recovery;
    readonly DispatcherTimer checkpoint = new() { Interval = TimeSpan.FromMilliseconds(500) };

    internal void EnableRecovery(string directory)
    {
        recovery = new DraftStore(directory);
        checkpoint.Tick += (_, _) => FlushEdits();
        foreach (var field in new[] { Editor, NoteTitle, NotePath, Wish, ProjectName, Client, Keywords, ProjectFolder })
            field.TextChanging += (_, _) => ScheduleEdits();
    }

    void ScheduleEdits()
    {
        if (recovery == null || !Note.IsVisible || Editor.IsReadOnly) return;
        checkpoint.Stop();
        checkpoint.Start();
    }

    void Recover(RouteForm form)
    {
        if (recovery == null || results.GetValueOrDefault(current).State != "draft") return;
        form.Source = DraftStore.Hash(results[current].Message);
        try
        {
            if (recovery.Read(current, form.Source) is not { } saved) return;
            form.Restoring = saved;
            form.LastSaved = Fingerprint(saved);
            edits[current] = Editor.Text = saved.Markdown;
            form.Title = saved.Title;
            form.Wish = saved.Wish;
            // Keep the proposed edits, but require a new explicit selection for every board change.
            form.Tasks.Offer(saved.Suggestions);
            form.Tasks.Expanded = saved.Suggestions.Tasks.Length + saved.Suggestions.Closes.Length > 0;
            Status.Text = "Edits restored. Review the destination and select tasks again.";
        }
        catch (Exception) { Status.Text = "Cannot read local edits. Showing the original draft."; }
    }

    static void RestoreDestination(RouteForm form, ReviewCatalog catalog)
    {
        if (form.Restoring is not { } saved) return;
        if (!form.Reselecting) form.Title = saved.Title;
        if (saved.Mode != catalog.Mode || saved.Root != catalog.Root ||
            (catalog.Mode == "notion" && (catalog.DatabaseID == null || catalog.DatabaseID != saved.DatabaseID)))
        {
            // Never reopen an arbitrary stored path or contact Notion on behalf of a recovery file.
            if (form.Reselecting)
            {
                // A second selection explicitly chooses the fresh catalog instead.
                form.Restoring = null;
                return;
            }
            form.Reselecting = true;
            form.Options = null;
            form.Error = "The destination changed. Choose Save to again.";
            form.Path = "";
            return;
        }
        form.Path = saved.Path;
        form.Project = saved.Project;
        form.Editing = saved.Project != null;
        if (form.Editing) form.BeforeProject = (catalog.Path, catalog.Reason);
        form.Restoring = null;
    }

    static DraftEdits Snapshot(RouteForm form, string text) =>
        new(form.Source, text, form.Title, form.Path, form.Options?.Mode ?? "", form.Options?.Root ?? "",
            form.Wish, form.Project, new(form.Tasks.Adds.Select(t => t.Value).ToArray(),
                form.Tasks.Closes.Select(t => t.Value).ToArray(), form.Tasks.Project), form.Options?.DatabaseID);

    static string Fingerprint(DraftEdits value) => DraftStore.Hash(JsonSerializer.Serialize(value));

    internal bool FlushEdits()
    {
        checkpoint.Stop();
        if (recovery == null || !Note.IsVisible || Editor.IsReadOnly ||
            !routes.TryGetValue(current, out var form) || form.Source == "" ||
            pending.Contains(current)) return true;
        try
        {
            CaptureForm();
            var snapshot = Snapshot(form, Editor.Text ?? "");
            if (form.Options == null && form.Restoring is { } saved)
                snapshot = saved with { Title = snapshot.Title, Markdown = snapshot.Markdown,
                    Wish = snapshot.Wish, Suggestions = snapshot.Suggestions };
            // Even a disconnected vault or an unavailable Notion account must allow edits.
            if (form.Options == null && form.LastSaved == "" && form.Restoring == null &&
                DraftStore.Hash(snapshot.Markdown) == form.Source && snapshot.Title == "" && snapshot.Path == "" &&
                snapshot.Suggestions.Tasks.Length == 0) return true;
            string fingerprint = Fingerprint(snapshot);
            if (fingerprint == form.LastSaved) return true;
            recovery.Save(current, snapshot);
            form.LastSaved = fingerprint;
            return true;
        }
        catch (Exception)
        {
            Status.Text = "Cannot keep local edits. Save the note or free disk space before quitting.";
            return false;
        }
    }

    void ClearRecovery(string folder)
    {
        try { recovery?.Clear(folder); }
        catch (Exception) { Notification?.Invoke("Note saved. A copy of the edits remains in the settings folder."); }
    }
}
