using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Platform.Storage;

namespace Notchscribe.Desktop;

public partial class ReviewView
{
    internal record ProjectInput(string Name, string Client, string Keywords, string Folder);
    internal record Choice(string Mode, string Root, string Title, string Path, ProjectInput? Project, string Markdown, string Wish, Actions? Actions = null, string? DatabaseID = null);
    internal record ProjectOption(string Name, string Path);
    internal record ReviewCatalog(string Mode, string Root, string Title, string Prefix, string Inbox, string Path,
        string Reason, ProjectOption[] Projects, string[] Folders, bool CanRegister, string? DatabaseID = null);
    internal record Receipt(string Markdown, string Location, string[] Problems);
    internal record Proposal(string Path, string Why, ProjectInput? Project);

    // Keep form state with its recording even when a delayed reply arrives on another tab.
    sealed class RouteForm
    {
        public ReviewCatalog? Options;
        public DraftEdits? Restoring;
        public bool Reselecting;
        public string Source = "", LastSaved = "";
        public string Title = "", Path = "", Wish = "", Reason = "", Error = "";
        public ProjectInput? Project;
        public (string Path, string Reason)? BeforeProject;
        public bool Editing, Asking;
        public readonly TaskForm Tasks = new();
        public bool Notion => Options?.Mode == "notion";
        public bool Local => Options?.Mode is "folder" or "obsidian";
    }

    readonly Dictionary<string, RouteForm> routes = [];
    readonly Dictionary<string, Receipt> receipts = [];
    internal string InitialRoute = "automatic";
    internal bool PickingFolder { get; private set; }
    RouteForm Form => routes[current];
    static T Decode<T>(string text) => JsonSerializer.Deserialize<T>(text, JsonSerializerOptions.Web)!;

    void SetUpRouting()
    {
        ModeMenu.Click += (_, _) => Choices.Show(ModeMenu, [
            ("Configured vault", () => LoadRoutes("obsidian")),
            ("Configured Markdown folder", () => LoadRoutes("folder")),
            ("Choose Obsidian vault…", () => PickFolder("obsidian")),
            ("Choose Markdown folder…", () => PickFolder("folder")),
            ("Notion · load projects", () => LoadRoutes("notion")),
            ("Recording folder", () => LoadRoutes("recording"))
        ]);
        ProjectMenu.Click += (_, _) => ShowProjects();
        Browse.Click += (_, _) => PickFolder("path");
        BrowseProject.Click += (_, _) => PickFolder("project");
        NewProject.Click += (_, _) => EditProject();
        CancelProject.Click += (_, _) => UndoRegistration();
        UndoProject.Click += (_, _) => UndoRegistration();
        PlanProject.Click += (_, _) => SendChoice("plan");
        Ask.Click += (_, _) =>
        {
            CaptureForm();
            Form.Asking = !Form.Asking;
            RenderRouting();
            if (Form.Asking) Wish.Focus();
        };
        Suggest.Click += (_, _) => SendChoice("suggest");
        Approve.Click += (_, _) => SendChoice("approve");
        foreach (var field in new[] { NoteTitle, NotePath, Editor })
            field.TextChanged += (_, _) => ShowTarget();
    }

    void CaptureForm()
    {
        if (!Routing.IsVisible || !Note.IsVisible || !routes.TryGetValue(current, out var item)) return;
        item.Title = NoteTitle.Text ?? "";
        item.Path = NotePath.Text ?? "";
        item.Wish = Wish.Text ?? "";
        if (item.Editing)
            item.Project = new ProjectInput(ProjectName.Text ?? "", Client.Text ?? "", Keywords.Text ?? "",
                item.Local ? ProjectFolder.Text ?? "" : "");
    }

    void EditProject(bool useFolder = false)
    {
        CaptureForm();
        Form.BeforeProject ??= (Form.Path, Form.Reason);
        var folder = useFolder ? Form.Path : "";
        Form.Project ??= new ProjectInput(Path.GetFileName(folder), "", "", folder);
        Form.Editing = true;
        Form.Asking = false;
        Form.Error = "";
        RenderRouting();
        ProjectName.Focus();
    }

    void UndoRegistration()
    {
        if (Form.BeforeProject is { } previous) UsePath(previous.Path, previous.Reason);
    }

    void ShowProjects()
    {
        CaptureForm();
        var options = Form.Options!;
        var choices = new List<(string, Action)>
        {
            (Form.Notion ? "No project" : "Inbox", () => UsePath(options.Inbox))
        };
        choices.AddRange(options.Projects.Select(project =>
            (project.Name, (Action)(() => UsePath(project.Path, project.Name)))));
        if (Form.Local)
        {
            choices.AddRange(options.Folders.Where(folder => !options.Projects.Any(project => project.Path == folder))
                .Select(folder => ("↳ " + folder, (Action)(() => UsePath(folder)))));
            choices.Add(("Choose existing folder…", () => PickFolder("path")));
            if (Form.Project == null && Form.Path.Length > 0 && Form.Path != options.Inbox)
                choices.Add(("Use this folder as a project…", () => EditProject(true)));
            choices.Add(("New folder…", () =>
            {
                UsePath("");
                NotePath.Focus();
            }));
        }
        Choices.Show(ProjectMenu, choices);
    }

    void UsePath(string path, string reason = "")
    {
        CaptureForm();
        Form.Project = null;
        Form.BeforeProject = null;
        Form.Editing = Form.Asking = false;
        Form.Path = path;
        Form.Error = "";
        Form.Reason = reason;
        RenderRouting();
    }

    async void PickFolder(string kind)
    {
        if (PickingFolder || TopLevel.GetTopLevel(this) is not { } top) return;
        var recording = current;
        PickingFolder = true;
        try
        {
            bool relative = kind is "path" or "project";
            var root = Form.Options?.Root;
            var start = relative && root != null ? await top.StorageProvider.TryGetFolderFromPathAsync(root) : null;
            var selection = await top.StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions
            {
                Title = relative ? "Choose a folder under " + root : "Choose the notes folder",
                SuggestedStartLocation = start
            });
            if (current != recording || selection.FirstOrDefault()?.TryGetLocalPath() is not { } path) return;
            if (!relative) { LoadRoutes(kind, path); return; }
            var subfolder = Path.GetRelativePath(root!, path).Replace('\\', '/');
            if (Path.IsPathRooted(subfolder) || subfolder == ".." || subfolder.StartsWith("../", StringComparison.Ordinal))
            {
                Reason.Text = "Choose a folder inside this destination, or change Save to first.";
                return;
            }
            if (kind == "path") UsePath(subfolder == "." ? "" : subfolder);
            else
            {
                ProjectFolder.Text = subfolder == "." ? "" : subfolder;
                if (string.IsNullOrWhiteSpace(ProjectName.Text)) ProjectName.Text = Path.GetFileName(path);
            }
        }
        catch (Exception) { Reason.Text = "Could not open the folder. Check access and try again."; }
        finally { PickingFolder = false; }
    }

    void LoadRoutes(string mode, string root = "") => SendChoice("routes", mode, root);

    void SendChoice(string action, string? mode = null, string? root = null)
    {
        CaptureForm();
        var item = Form;
        if (action == "plan" && item.Local && item.Project is { } project && string.IsNullOrWhiteSpace(project.Folder))
            item.Project = project with { Folder = project.Name.Trim() };
        FlushEdits();
        var choice = new Choice(mode ?? item.Options!.Mode, root ?? item.Options!.Root, item.Title, item.Path,
            item.Project, Editor.Text ?? "", item.Wish, action == "approve" ? item.Tasks.Selected() : null, item.Options?.DatabaseID);
        var text = JsonSerializer.Serialize(choice, JsonSerializerOptions.Web);
        if (action == "approve") { Request(action, text); return; }
        if (!pending.Add(current)) return;
        StatusChanged?.Invoke();
        edits[current] = choice.Markdown;
        Routing.IsEnabled = Editor.IsEnabled = Approve.IsEnabled = TaskSection.IsEnabled = false;
        Progress.IsVisible = true;
        Reason.Text = action switch
        {
            "suggest" or "tasks" => $"Asking {provider}…",
            "plan" => "Checking the project…",
            _ => "Loading destinations…"
        };
        service!.Send(action, current, text);
    }

    void ReceiveRoute(string folder, string state, string message)
    {
        var item = routes[folder];
        item.Error = "";
        switch (state)
        {
            case "taskChoices":
                item.Tasks.Offer(Decode<Actions>(message));
                break;
            case "routes":
                var data = Decode<ReviewCatalog>(message);
                item.Options = data;
                item.Path = data.Path;
                if (item.Title == "") item.Title = data.Title;
                item.Project = null;
                item.BeforeProject = null;
                item.Editing = item.Asking = false;
                item.Reason = data.Reason;
                RestoreDestination(item, data);
                if (item.Options != null && item.Source != "" && item.LastSaved == "")
                    item.LastSaved = Fingerprint(Snapshot(item, edits.GetValueOrDefault(folder, "")));
                break;
            case "planned":
                item.Path = message;
                item.Reason = item.Local ? $"Register {item.Project!.Name} · {item.Project.Folder}/00_Transcriptions" :
                    $"Register {item.Project!.Name} in Notion on save";
                item.Editing = false;
                break;
            case "suggested":
                var suggestion = Decode<Proposal>(message);
                if (suggestion.Project != null) item.BeforeProject = (item.Path, item.Reason);
                item.Project = suggestion.Project;
                item.Editing = suggestion.Project != null;
                item.Asking = false;
                if (!item.Editing) item.Path = suggestion.Path;
                item.Reason = suggestion.Why;
                break;
            case "routeFailed":
                item.Error = message;
                break;
        }
        if (folder == current) RenderRouting();
    }

    void RenderRouting()
    {
        if (!routes.TryGetValue(current, out var item))
        {
            routes[current] = new();
            NoteTitle.Text = NotePath.Text = Wish.Text = "";
            Recover(Form);
            RenderRouting();
            LoadRoutes(InitialRoute);
            return;
        }
        var options = item.Options;
        bool busy = pending.Contains(current);
        Routing.IsEnabled = Editor.IsEnabled = TaskSection.IsEnabled = !busy;
        Progress.IsVisible = busy;
        NoteTitle.Text = item.Title;
        ModeLabel.Text = options?.Mode switch
        {
            "obsidian" => "Obsidian · " + Path.GetFileName(options.Root),
            "folder" => "Markdown · " + Path.GetFileName(options.Root),
            "notion" => "Notion · " + options.Root,
            "recording" => "Recording folder",
            _ => "Choose destination"
        };
        ToolTip.SetTip(ModeMenu, options?.Root);
        bool hasProjects = item.Local || item.Notion;
        ProjectMenu.IsVisible = hasProjects;
        NewProject.IsVisible = options?.CanRegister == true && !item.Editing;
        NewProject.Content = item.Project == null ? "+ New" : "Edit";
        UndoProject.IsVisible = item.Project != null && !item.Editing;
        PathRow.IsVisible = hasProjects && !item.Editing;
        Browse.IsVisible = item.Local && item.Project == null;
        PathLabel.Text = item.Notion ? "Project" : "Folder";
        NotePath.PlaceholderText = item.Notion ? "No project" : "Relative path or leave empty for root";
        NotePath.IsReadOnly = item.Notion || item.Project != null;
        NotePath.Text = item.Path;
        Registration.IsVisible = item.Editing;
        ProjectFolderRow.IsVisible = item.Local;
        ProjectFolder.PlaceholderText = "Project folder (defaults to name)";
        ProjectHint.Text = item.Notion ? "Create in Notion on save. Keywords stay on this device." :
            "On save, reuse existing folders or create Notes and 00_Transcriptions.";
        ProjectName.Text = item.Project?.Name;
        Client.Text = item.Project?.Client;
        Keywords.Text = item.Project?.Keywords;
        ProjectFolder.Text = item.Project?.Folder;
        Wish.Text = item.Wish;
        Ask.IsVisible = service?.CanGenerate == true && hasProjects && !item.Editing && item.Project == null;
        Ask.Content = item.Asking ? "Cancel" : "Suggest…";
        Suggestion.IsVisible = item.Asking;
        Disclosure.Text = $"Send the title, first 4,000 characters, project names, relative folders and your preference to {provider}.";
        Reason.Text = busy ? "" : item.Error != "" ? item.Error : item.Reason;
        if (item.Notion && !item.Editing && item.Error == "" && !busy)
            Reason.Text = (item.Reason == "" ? "" : item.Reason + ". ") + "Save sends the note and transcript to Notion.";
        Approve.Content = item.Project != null && !item.Editing ? "Save + register" : item.Notion ? "Save to Notion" : "Save note";
        RenderTasks(item);
        ShowTarget();
        ScheduleEdits();
    }

    void ShowTarget()
    {
        if (!Note.IsVisible || Editor.IsReadOnly || !routes.TryGetValue(current, out var item)) return;
        var options = item.Options;
        Approve.IsEnabled = options != null && !pending.Contains(current) && !item.Editing &&
            !string.IsNullOrWhiteSpace(Editor.Text) && !string.IsNullOrWhiteSpace(NoteTitle.Text);
        var title = NoteTitle.Text?.Trim() ?? "";
        var path = NotePath.Text ?? "";
        var target = options == null || item.Editing ? "" :
            item.Notion ? $"{options.Root} / {title}" :
            options.Mode == "recording" ? "Recording folder / note.md" :
            Path.Join(options.Root, path, options.Prefix + title + ".md");
        Destination.Text = target;
        ToolTip.SetTip(Destination, target);
        if (!item.Editing && item.Local && item.Project == null && !pending.Contains(current) && item.Error == "")
            Reason.Text = path != item.Path ? "Missing folders will be created on save." : item.Reason;
    }
}
