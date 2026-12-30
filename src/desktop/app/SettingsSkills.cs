using Avalonia.Controls;

namespace Notchscribe.Desktop;

public partial class SettingsWindow
{
    readonly Dictionary<string, string> skillResults = [];
    readonly StackPanel skillRows = new() { Spacing = 16 };
    Button installSelected = null!;
    IEnumerable<ProviderProfile> Accounts => p.Providers.Where(x => x.Kind != "api");
    readonly List<(ProviderProfile Profile, CheckBox Install, TextBlock Result)> installs = [];

    void Skills()
    {
        Group("Notchscribe · " + AssistantTools.Version, Label("Install meetings, note and tasks together. Confirmed changes apply immediately. Restart the assistant session afterwards.", true));
        installSelected = Confirm("Install selected", InstallSelected);
        pages[^1].Children.Add(skillRows);
        pages[^1].Children.Add(installSelected);
    }

    void RefreshSkills()
    {
        skillRows.Children.Clear();
        installs.Clear();
        foreach (var item in Accounts)
        {
            var name = Label(item.Name);
            name.Classes.Add("subheading");
            var state = Label(skillResults.GetValueOrDefault(item.Key, ""), true);
            async Task Command(string operation)
            {
                state.Text = "";
                skillResults.Remove(item.Key);
                state.Text = skillResults[item.Key] = await AssistantTools.Skills(item, operation);
            }
            var install = Toggle("Install or update skills", false, _ => { });
            installs.Add((item, install, state));
            Control actions = Guided ? install : Line(ActionButton("Check", () => Command("check")),
                Confirm("Install / update", () => Command("install")), Confirm("Remove", () => Command("remove")));
            var path = item.Command + (item.ConfigFolder == "" ? "" : "\n" + item.ConfigFolder);
            skillRows.Children.Add(new StackPanel { Spacing = 6, Children = { name, Label(path, true), actions, state } });
        }
        installSelected.IsVisible = Guided && installs.Count > 0;
        if (installs.Count == 0) skillRows.Children.Add(Label("Add a Claude Code or Codex account in Providers first.", true));
    }

    async Task InstallSelected()
    {
        int ok = 0, failed = 0;
        foreach (var (item, install, result) in installs.Where(x => x.Install.IsChecked == true))
        {
            result.Text = "Installing…";
            skillResults.Remove(item.Key);
            try
            {
                result.Text = skillResults[item.Key] = await AssistantTools.Skills(item, "install");
                install.IsChecked = false;
                ok++;
            }
            catch (Exception ex)
            {
                result.Text = ex is InvalidOperationException or InvalidDataException ? ex.Message : "Installation failed. Check this launcher.";
                failed++;
            }
        }
        Message.Text = ok + failed == 0 ? "Select an assistant first." : $"{ok} verified · {failed} failed";
    }
}
