using Avalonia.Controls;
using System.Text.Json;

namespace Notchscribe.Desktop;

public partial class SettingsWindow
{
    readonly TextBlock baseLabel = new(), baseHint = Label("", true);
    readonly StackPanel baseFields = new() { Spacing = 8 };
    readonly StackPanel localFields = new() { Spacing = 8 };
    string[] views = [];
    string scanned = "", suggested = "";
    Button makeBase = null!, createFolder = null!;
    bool CanScan
    {
        get
        {
            if (!Path.IsPathFullyQualified(p.Vault) || !Directory.Exists(p.Vault)) return false;
            var folder = Path.TrimEndingDirectorySeparator(Path.GetFullPath(p.Vault));
            return Path.GetDirectoryName(folder) != null &&
                !folder.Equals(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), StringComparison.OrdinalIgnoreCase);
        }
    }
    string BaseTitle => p.CallsBase switch
    {
        "off" => "No Base",
        "auto" => suggested.Length > 0 ? "Automatic · " + suggested : "Automatic",
        _ => p.CallsBase
    };

    void ValidateArchive()
    {
        if (p.Destination == "obsidian" && Directory.Exists(p.Vault) && !CanScan)
            throw new InvalidDataException("Choose a specific vault folder first.");
        if (p.Destination == "notion" && (p.NotionDisconnected || p.Database.Length == 0))
            throw new InvalidDataException("Connect Notion and choose a database first.");
    }

    void UpdateArchive()
    {
        bool notion = p.Destination == "notion";
        localFields.IsVisible = !notion;
        baseFields.IsVisible = p.Destination == "obsidian";
        notionGroup.IsVisible = !Guided || notion;
        createFolder.IsVisible = !Directory.Exists(p.Vault);
        baseLabel.Text = BaseTitle;
        ToolTip.SetTip(baseLabel, BaseTitle);
        makeBase.IsVisible = !Guided && p.Saved && p.CallsBase == "auto" && suggested == "" &&
            !File.Exists(Path.Combine(p.Vault, "Calls.base"));
        baseHint.Text = p.CallsBase switch
        {
            "off" => "Keep saving notes and transcripts without creating a Base.",
            "auto" when suggested.Length > 0 => "Existing call list found. Its views will stay unchanged.",
            "auto" => "Reuses an existing call list or creates Calls.base on the first approved save.",
            _ when scanned == p.Vault && !views.Contains(p.CallsBase) => "Selected Base unavailable. Choose another or use Automatic.",
            _ => "Keep this Base and its filters. No new file will be created."
        };
    }

    async Task FindBases()
    {
        if (p.Destination != "obsidian") return;
        if (!CanScan) throw new InvalidDataException("Choose a specific vault folder first.");
        var path = p.Vault;
        var found = await Preferences.Command(new { action = "findBases", folder = path });
        if (path != p.Vault) return;
        views = JsonSerializer.Deserialize<string[]>(found["paths"]) ?? [];
        suggested = found["suggested"];
        scanned = path;
        UpdateArchive();
        Message.Text = views.Length == 0 ? "No existing Bases found." : $"{views.Length} existing Bases found.";
    }

    void ArchiveFields()
    {
        var chooseBase = ChoiceButton(baseLabel);
        chooseBase.Click += async (_, _) =>
        {
            if (CanScan && scanned != p.Vault) await Run(FindBases);
            Choices.Show(chooseBase, new[] { "auto", "off" }.Concat(views).Select(id =>
                (id switch { "auto" => "Automatic", "off" => "No Base", _ => id },
                 (Action)(() => { p.CallsBase = id; UpdateArchive(); }))));
        };
        makeBase = Confirm("Create Calls.base", async () =>
        {
            if (!p.Saved || p.Destination != "obsidian" || savedTarget != TransferTarget)
                throw new InvalidOperationException("Save your Obsidian vault first, then reopen Notes.");
            await FindBases();
            if (suggested.Length > 0) { Message.Text = "Found an existing call list. Left unchanged."; return; }
            var result = await Preferences.Command(new { action = "callsBase", folder = p.Vault });
            await FindBases();
            Message.Text = result["message"];
        });
        baseFields.Children.Add(Row("Call list", Fill(chooseBase, ActionButton("Find Bases", FindBases))));
        baseFields.Children.Add(baseHint);
        baseFields.Children.Add(makeBase);
        createFolder = Confirm("Create folder now", async () =>
        {
            if (!Path.IsPathFullyQualified(p.Vault) || File.Exists(p.Vault))
                throw new InvalidDataException("Choose a full folder path.");
            Directory.CreateDirectory(p.Vault);
            UpdateArchive();
            if (p.Destination == "obsidian") await FindBases();
        });
        localFields.Children.Add(Folder("Notes folder", p.Vault, value =>
        {
            if (p.Vault == value) return;
            p.Vault = value;
            scanned = suggested = "";
            views = [];
            if (p.CallsBase != "off") p.CallsBase = "auto";
            UpdateArchive();
        }, FindBases));
        localFields.Children.Add(createFolder);
        localFields.Children.Add(Row("No project", Input(p.Inbox, v => p.Inbox = v, "Meetings inbox")));
        localFields.Children.Add(Row("Pictures", Input(p.Pictures, v => p.Pictures = v, "Attachments")));
        localFields.Children.Add(baseFields);
        var destination = Pick(Place(p.Destination), Destinations, v =>
        {
            p.Destination = Destination(v);
            UpdateArchive();
            if (p.Destination == "obsidian" && CanScan && scanned != p.Vault) _ = Run(FindBases);
        });
        Group("Default destination", Row("Save to", destination), localFields);
    }
}
