using System.Text.Json;

// Standalone fake CLI. Never calls a provider or writes the supplied prompt.
string prompt = Console.In.ReadToEnd();
if (prompt.Length == 0 || prompt.Contains("PRIVATE_FRAME") || args.Any(a => a.Contains("Example sentence")) ||
    Environment.GetEnvironmentVariable("NOTCHSCRIBE_NOTION_TOKEN") != null ||
    File.Exists("meeting.json")) return 1;
bool codex = args.FirstOrDefault() == "exec";
if (codex ? !args.Contains("read-only") || !args.Contains("--ephemeral") :
    !args.Contains("--strict-mcp-config") || !args.Contains("--no-session-persistence") ||
    !args.Contains("--tools=") || args.Contains("--tools")) return 2;
if (Environment.GetEnvironmentVariable("FIXTURE_EXPECT_ACCOUNT") is { } account)
{
    var dir = Environment.GetEnvironmentVariable(codex ? "CODEX_HOME" : "CLAUDE_CONFIG_DIR");
    var other = Environment.GetEnvironmentVariable(codex ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME");
    if (dir == null || other != null || File.ReadAllText(Path.Combine(dir, "test-profile")) != account) return 4;
}
string SampleAnswer()
{
    using var data = JsonDocument.Parse(prompt.Substring(prompt.IndexOf('{')));
    var quote = data.RootElement.GetProperty("results")[0].GetProperty("quotes")[0];
    string code = quote.GetProperty("text").GetString()!.TrimEnd('.').Split(' ').Last();
    return JsonSerializer.Serialize(new { code, seconds = quote.GetProperty("time").GetInt32() });
}
var answer = prompt.StartsWith("Meeting search exercise.") ? """{"project":"Orbit","query":"launch","transcripts":true}""" :
    prompt.StartsWith("Meeting search result.") ? SampleAnswer() :
    prompt.StartsWith("Suggest a filing") ? """{"path":"Atlas/Notes","why":"Project keyword."}""" :
    prompt.Contains("Open tasks in this project") ? """{"tasks":[{"title":"Send details","person":"You"}],"closes":[]}""" :
    prompt.Contains("Example sentence") && prompt.Contains("Example marker") && prompt.Contains("Example point")
        ? "# Atlas review\n\n## Decisions\n\nCheck the draft." : "";
if (answer == "") return 3;
Console.WriteLine(codex ? JsonSerializer.Serialize(new { type = "item.completed", item = new { type = "agent_message", text = answer } }) :
    JsonSerializer.Serialize(new { result = answer, is_error = false }));
return 0;
