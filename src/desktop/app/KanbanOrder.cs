using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using static Notchscribe.Desktop.BoardView;

namespace Notchscribe.Desktop;

// Layout belongs to this desktop. Do not write ranks into shared Markdown files
// or change the deadline ordering used by Today and the widget.
internal sealed class KanbanOrder
{
    readonly string? path;
    readonly Dictionary<string, string[]> lanes = [];

    internal KanbanOrder(string? path = null)
    {
        this.path = path;
        if (path == null || !File.Exists(path)) return;
        try
        {
            var saved = JsonSerializer.Deserialize<Dictionary<string, string[]>>(File.ReadAllBytes(path));
            if (saved == null) return;
            foreach (var status in BoardTasks.Columns)
                if (saved.GetValueOrDefault(status) is { } ids) lanes[status] = ids;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { }
    }

    internal static string FileFor(string folder)
    {
        var key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(folder)));
        return Path.Combine(Preferences.Root, $"kanban-{key}.json");
    }

    internal Item[] Apply(string status, IEnumerable<Item> sorted)
    {
        var items = sorted.ToArray();
        if (!lanes.TryGetValue(status, out var ids)) return items;
        // Only permute known IDs. New tasks keep their normal due-date slots.
        var rank = new Dictionary<string, int>();
        foreach (var id in ids)
            if (!string.IsNullOrEmpty(id)) rank.TryAdd(id, rank.Count);
        var known = items.Where(t => rank.ContainsKey(t.Id)).OrderBy(t => rank[t.Id]).ToArray();
        int next = 0;
        for (int i = 0; i < items.Length; i++)
            if (rank.ContainsKey(items[i].Id)) items[i] = known[next++];
        return items;
    }

    internal bool Place(Data data, string status, string id, string? before, string? after)
    {
        var others = data.Tasks.Where(t => t.Status == status && t.Id != id);
        var ids = Apply(status, BoardTasks.Ordered(others, BoardTasks.Day(DateTime.Today))).Select(t => t.Id).ToList();
        int index = before == null ? -1 : ids.IndexOf(before);
        if (index < 0 && after != null) index = ids.IndexOf(after) + 1;
        ids.Insert(Math.Max(0, index), id);
        foreach (var key in lanes.Keys)
            if (key != status) lanes[key] = lanes[key].Where(other => other != id).ToArray();
        lanes[status] = ids.ToArray();
        if (path == null) return true;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllBytes(path + ".tmp", JsonSerializer.SerializeToUtf8Bytes(lanes));
            File.Move(path + ".tmp", path, true);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }
}
