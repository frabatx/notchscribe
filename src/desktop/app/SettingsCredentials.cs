using Avalonia.Controls;
#if WINDOWS
using Windows.Security.Credentials;
#endif

namespace Notchscribe.Desktop;

// The Mac bridge reads and writes Keychain. On Windows only the selected
// operation receives the credential from the current user's vault.
internal static class Credentials
{
#if WINDOWS
    const string Resource = "Notchscribe Desktop";
#endif
    internal static string Read(string kind)
    {
#if WINDOWS
        try
        {
            var item = new PasswordVault().Retrieve(Resource, kind);
            item.RetrievePassword();
            return item.Password;
        }
        catch (Exception ex) when (ex.HResult == unchecked((int)0x80070490)) { }
#endif
        return "";
    }

    internal static void Save(string kind, string value)
    {
#if WINDOWS
        var vault = new PasswordVault();
        if (value.Length > 0) vault.Add(new PasswordCredential(Resource, kind, value));
        else if (Read(kind).Length > 0) vault.Remove(vault.Retrieve(Resource, kind));
#endif
    }
}

public partial class SettingsWindow
{
    readonly TextBlock databaseLabel = new();
    Dictionary<string, string> databases = [];

    async Task Databases(bool connect, string value)
    {
        var result = await Preferences.Command(new { action = connect ? "connect" : "databases",
            token = connect ? value : Credentials.Read("notion") });
        if (connect) Credentials.Save("notion", value);
        p.NotionDisconnected = false;
        databases = result.Where(x => x.Key.StartsWith("db_", StringComparison.Ordinal))
            .ToDictionary(x => x.Key[3..], x => x.Value);
        if (!databases.ContainsKey(p.Database))
        {
            p.Database = p.DatabaseName = "";
            databaseLabel.Text = "Choose database…";
        }
        Message.Text = result["account"] + $" · {databases.Count} databases";
    }

    async Task Schema(string action)
    {
        if (p.Database == "") throw new InvalidOperationException("Choose a database first.");
        Message.Text = (await Preferences.Command(new { action, database = p.Database, token = Credentials.Read("notion") },
            action == "callViews" ? 180 : 45))["message"];
    }

    Control Credential(string kind)
    {
        bool notion = kind == "notion";
        var entry = new TextBox { PasswordChar = '●', MaxLength = 1000 };
        async Task Verify(bool save)
        {
            var token = entry.Text?.Trim() ?? "";
            entry.Text = "";
            if (save && token.Length == 0) throw new InvalidOperationException("Paste a key first.");
            if (notion) await Databases(save, token);
            else
            {
                if (token.Length == 0) token = Credentials.Read(kind);
                var result = await Preferences.Command(new { action = save ? "storeKey" : "testKey", token });
                if (save) Credentials.Save(kind, token);
                Message.Text = result["message"];
            }
        }
        async Task Remove()
        {
            if (OperatingSystem.IsMacOS())
                await Preferences.Command(new { action = notion ? "disconnect" : "forgetKey" });
            else Credentials.Save(kind, "");
            if (notion)
            {
                p.Database = p.DatabaseName = "";
                databaseLabel.Text = "Choose database…";
                databases.Clear();
                p.NotionDisconnected = true;
                entry.Text = "";
            }
            Message.Text = notion && p.Destination == "notion"
                ? "Disconnected. Choose a new notes destination." : "Credential removed.";
        }
        return new StackPanel
        {
            Spacing = 7,
            Children = { Row(notion ? "Integration secret" : "API key", entry),
                Line(Confirm(notion ? "Connect" : "Save key", () => Verify(true)),
                    ActionButton(notion ? "Refresh" : "Test", () => Verify(false)),
                    Confirm(notion ? "Disconnect" : "Remove", Remove)),
                Label(OperatingSystem.IsMacOS() ? "Changes apply immediately to the Keychain shared with the Mac app."
                    : "Changes apply immediately to Windows Credential Manager.", true) }
        };
    }
}
