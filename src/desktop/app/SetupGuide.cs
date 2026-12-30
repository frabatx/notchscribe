using Avalonia.Controls;
using System.Text.Json;

namespace Notchscribe.Desktop;

// The guide presents the same draft and controls as Settings. Back, the sidebar
// and Cancel never silently commit a different set of preferences.
public partial class SettingsWindow
{
    static readonly (int? Page, string Title, string Hint)[] Guide =
    [
        (0, "Welcome to Notchscribe", "Choose how you appear in notes. Recording starts only when you press Record."),
        (5, "Where should notes go?", "You review every note before saving. Calls without a project go to your inbox or to the same Notion database."),
        (2, "Choose an assistant", "Drafting shares transcript text, marked moments and typed points with your chosen assistant."),
        (3, "Connect your skills", "Choose which assistants can find past calls, draft notes and work with tasks. Installation is optional."),
        (null, "Try meeting search", "Try a fictional call before saving. You can finish without running a test.")
    ];
    int step;
    internal bool InSetup => Guided;
    internal int CurrentStep => step;
    StackPanel panelOptions = null!, updateOptions = null!, advanced = null!, transferGroup = null!, notionGroup = null!;
    StackPanel customPresets = null!, voiceLibrary = null!;
    readonly TextBlock summary = Label("", true);
    readonly StackPanel checks = new() { Spacing = 9 };
    readonly Dictionary<string, string> testResults = [];


    void Setup()
    {
        foreach (var _ in Guide)
            Steps.Children.Add(new Border { Classes = { "step" }, Height = 3, CornerRadius = new(1.5), Margin = new(0, 0, 5, 0) });
        Group("Your setup", summary);
        Group("Sample call", Label("Find the launch code from the Orbit call and the moment Sam said it.", true), checks);
        Group("After setup", Label("Start a new assistant session to use installed skills. You can return here from Settings → Setup guide.", true));
    }

    void Display(int index)
    {
        var current = Guide[step];
        var page = Guided ? current.Page ?? Pages.Length : index;
        Steps.IsVisible = StepHint.IsVisible = StepNumber.IsVisible = Guided;
        StepHint.Text = current.Hint;
        StepNumber.Text = $"Step {step + 1} of {Guide.Length}";
        for (int i = 0; i < Steps.Children.Count; i++)
        {
            var bar = (Border)Steps.Children[i];
            bar.Classes.Set("active", i <= step);
        }
        Next.IsVisible = Guided && step < Guide.Length - 1;
        Previous.IsVisible = Guided && step > 0;
        Save.IsVisible = !Next.IsVisible;
        Save.Content = Guided ? "Finish" : "Save";
        Cancel.Content = Guided ? "Set up later" : "Cancel";
        Heading.Text = Guided ? current.Title : Pages[index];
        for (int i = 0; i < pages.Count; i++) pages[i].IsVisible = page == i;
        panelOptions.IsVisible = updateOptions.IsVisible = advanced.IsVisible = transferGroup.IsVisible = !Guided;
        customPresets.IsVisible = voiceLibrary.IsVisible = !Guided;
        if (Guided && step == 0)
        {
            // Share the capture and caption fields with the regular Settings pages.
            pages[1].IsVisible = pages[4].IsVisible = true;
        }
        if (page == 5)
        {
            UpdateArchive();
            if (Guided && p.Destination == "obsidian" && CanScan && scanned != p.Vault)
                _ = Run(FindBases);
        }
        if (page == 3) RefreshSkills();
        if (page == Pages.Length) ReviewSetup();
    }

    internal void GoToStep(int value)
    {
        if (!Guided || working || value < 0 || value >= Guide.Length) return;
        step = value;
        Message.Text = "";
        Display(Index);
        Scroll.Offset = default;
    }

    async void Advance()
    {
        if (!Guided || working) return;
        if (Guide[step].Page == 2)
        {
            try { p.PrepareProviders(); }
            catch (Exception ex) { Error(ex); return; }
        }
        if (Guide[step].Page == 5)
        {
            try
            {
                ValidateArchive();
                if (p.Destination != "notion" && !Directory.Exists(p.Vault))
                    throw new InvalidDataException("Choose an existing folder or create one first.");
                if (p.Destination == "obsidian" && CanScan && scanned != p.Vault)
                {
                    bool completed = false;
                    await Run(async () => { await FindBases(); completed = true; });
                    if (!completed) return;
                }
            }
            catch (Exception ex) { Error(ex); return; }
        }
        GoToStep(step + 1);
    }

    void ReviewSetup()
    {
        string archive = p.Destination == "notion" ? p.DatabaseName : p.Vault;
        string view = p.Destination == "obsidian" ? "\nCall list · " + BaseTitle : "";
        summary.Text = $"{Place(p.Destination)} · {archive}{view}\nDrafts · {AssistantName}";
        foreach (var item in Accounts)
            if (skillResults.TryGetValue(item.Key, out var status)) summary.Text += $"\n{item.Name} · {status}";
        checks.Children.Clear();
        void Test(ProviderProfile? item, string title)
        {
            string kind = item?.Kind ?? "local";
            string key = string.Join("\n", item?.Key ?? kind, p.Destination, p.Model);
            var outcome = Label(testResults.GetValueOrDefault(key, ""), true);
            outcome.IsVisible = outcome.Text?.Length > 0;
            async Task Execute()
            {
                outcome.Text = "Checking…";
                outcome.IsVisible = true;
                testResults.Remove(key);
                try
                {
                    using var data = new MemoryStream(JsonSerializer.SerializeToUtf8Bytes(
                        new { provider = kind, executable = item?.Resolve(), configFolder = item?.Folder, plain = p.Destination == "cartella", model = p.Model }));
                    var response = await DesktopCore.RunAsync<Dictionary<string, string>>("check-meetings", data, timeoutSeconds: 180);
                    if (response.TryGetValue("error", out var error)) throw new InvalidOperationException(error);
                    outcome.Text = testResults[key] = response["message"];
                }
                catch { outcome.Text = "Could not verify search."; throw; }
            }
            var button = kind == "local" ? ActionButton(title, Execute) : Confirm(title, Execute);
            checks.Children.Add(new StackPanel { Spacing = 3, Children = { button, outcome } });
        }
        Test(null, "Test on this device");
        var ready = Accounts.ToArray();
        checks.Children.Add(Label(ready.Length > 0 ?
            "Each test sends two fictional prompts to the selected assistant and may use your plan. It checks retrieval and timestamps separately from skill installation." :
            "No launcher selected. You can still search the sample on this device.", true));
        foreach (var item in ready) Test(item, "Test with " + item.Name);
        if (p.Destination == "notion")
            checks.Children.Add(Label("This sample stays out of Notion. Your agent needs its own read access to the calls database.", true));
    }
}
