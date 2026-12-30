using System.Text.Json;

namespace Notchscribe.Desktop;

// Keep the launcher separate from the vault. A project or recording cannot
// select the process that will receive a prompt.
internal sealed record WindowsAssistant(string Provider = "", string Executable = "", string Language = "en",
    string ConfigFolder = "", string ProviderName = "")
{
    internal string Title => ProviderName != "" ? ProviderName : Provider switch
    {
        "api" => "Claude API · " + Path.GetFileName(Executable),
        "claude" => "Claude Code · " + Path.GetFileName(Executable),
        "codex" => "Codex · " + Path.GetFileName(Executable),
        _ => ""
    };

    static string Config(WindowsPaths paths) => Path.Combine(paths.Data, "assistant.json");
    internal static WindowsAssistant Load(WindowsPaths paths)
    {
        try
        {
            var value = JsonSerializer.Deserialize<WindowsAssistant>(File.ReadAllText(Config(paths)), JsonSerializerOptions.Web);
            if (value is { Language: "it" or "en" } &&
                (value.Provider == "" || (value.Title != "" && Path.IsPathFullyQualified(value.Executable)
                    && value.Executable.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)))) return value;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException or ArgumentException) { }
        return new();
    }
}
