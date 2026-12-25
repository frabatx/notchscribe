using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Media;

namespace Notchscribe.Desktop;

public sealed record FollowUp(string Key, string Title, string? Assignee);

public partial class DraftView : UserControl
{
    // Demo navigation only. A real save belongs to the Swift core.
    bool notion;
    string folderProject = "Project Alfa", notionProject = "Project Alfa";
    string Project => notion ? notionProject : folderProject;
    public event Action<FollowUp[], string>? Saved;

    public DraftView() => InitializeComponent();

    public void SetMarker(string text) => MarkedPoint.Text = text;

    private void ToggleDestination(object? sender, RoutedEventArgs e)
    {
        notion = !notion;
        Destination.Text = notion ? "Notion" : "Obsidian";
        DestinationBadge.Background = Brush.Parse(notion ? "#737789" : "#8554DC");
        SaveLabel.Text = "Save to " + Destination.Text;
        RefreshRoute();
    }

    private void RefreshRoute() =>
        Route.Text = notion ? "Calls   /   " + Project : Project + "   /   Notes";

    private void EditProject(object? sender, RoutedEventArgs e)
    {
        ProjectForm.IsVisible = true;
        Summary.IsVisible = SaveButton.IsEnabled = ChooseProject.IsEnabled = DestinationButton.IsEnabled = false;
        ProjectName.Text = Project;
        PreviewProject(null, null);
        ProjectName.Focus();
        ProjectName.SelectAll();
    }

    private void PreviewProject(object? sender, TextChangedEventArgs? e)
    {
        if (Paths == null || UseProjectButton == null) return;
        var name = ProjectName.Text?.Trim() ?? "";
        var valid = name.Length > 0 && name.IndexOfAny(['/', (char)92]) < 0 && name != "." && name != "..";
        UseProjectButton.IsEnabled = valid;
        Paths.Text = !valid ? "Use a project name without path separators." :
            notion ? $"Calls → Project → {name}. Transcript inside the call." :
            $"{name}/Notes\n{name}/00_Transcriptions";
    }

    internal bool CloseEditor()
    {
        if (!ProjectForm.IsVisible) return false;
        ProjectForm.IsVisible = false;
        Summary.IsVisible = SaveButton.IsEnabled = ChooseProject.IsEnabled = DestinationButton.IsEnabled = true;
        ChooseProject.Focus();
        return true;
    }

    private void CancelProject(object? sender, RoutedEventArgs e) => CloseEditor();
    private void UseProject(object? sender, RoutedEventArgs e)
    {
        if (!UseProjectButton.IsEnabled) return;
        if (notion) notionProject = ProjectName.Text!.Trim();
        else folderProject = ProjectName.Text!.Trim();
        RefreshRoute();
        CloseEditor();
    }

    private FollowUp[] Selected()
    {
        var selected = new List<FollowUp>();
        void Include(CheckBox task, string key, string? assignee)
        {
            if (task.IsChecked == true)
                selected.Add(new FollowUp(key, task.Content!.ToString()!, assignee));
        }
        Include(PlanTask, "share", null);
        Include(TestTask, "test", "Marco");
        Include(DemoTask, "format", "Giulia");
        return selected.ToArray();
    }
    private void UpdateCount(object? sender, RoutedEventArgs e)
    {
        if (Count != null && PlanTask != null && TestTask != null && DemoTask != null) Count.Text = $"{Selected().Length} selected";
    }
    private void Save(object? sender, RoutedEventArgs e) => Saved?.Invoke(Selected(), Project);
}
