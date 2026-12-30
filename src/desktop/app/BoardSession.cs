using System.Globalization;
using System.Text.Json;
using static Notchscribe.Desktop.BoardView;

namespace Notchscribe.Desktop;

// One stream of snapshots for Today, the board and the widget. Serialize reads with
// writes so a slow widget refresh cannot replace the result of a more recent edit.
internal sealed class BoardSession
{
    readonly SemaphoreSlim gate = new(1, 1);
    internal Func<BoardView.Request, Task<Data>> Send = async request =>
    {
        using var stream = new MemoryStream(JsonSerializer.SerializeToUtf8Bytes(request, JsonSerializerOptions.Web));
        return await DesktopCore.RunAsync<Data>("board", stream);
    };
    internal event Action<Data>? Changed;
    internal event Action? Idle;
    int pending;
    internal bool Busy => pending > 0;
    internal Data? Current { get; private set; }

    internal async Task<Data> Run(BoardView.Request request)
    {
        pending++;
        await gate.WaitAsync();
        try
        {
            Data result;
            try { result = await Send(request); }
            catch (Exception) { result = new([], "", [], [], "Cannot reach the local board. Refresh to try again."); }
            if (result.Error == null || request.Action == "list")
            {
                Current = result;
                Changed?.Invoke(result);
            }
            return result;
        }
        finally
        {
            gate.Release();
            if (--pending == 0) Idle?.Invoke();
        }
    }

    internal void ForgetFolder()
    {
        Current = null;
        Changed?.Invoke(new([], "", [], [], "Loading tasks…"));
    }

    internal Task<Data> Refresh() => Run(new("list"));
    internal Task<Data> Move(Item item, string status) => Run(new("save", item, item with { Status = status }));
}

internal static class BoardTasks
{
    internal static readonly string[] Columns = ["To Do", "In Progress", "Waiting", "Done"];
    internal static string Day(DateTime date) => date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    internal static bool Late(Item t, string today) =>
        t.Status != "Done" && t.Due != null && string.CompareOrdinal(t.Due, today) < 0;

    internal static bool Matches(Data data, Item task, string search) =>
        search.Length == 0 || new[] { task.Id, task.Title, task.Description }.Concat(task.Assignees)
            .Concat(task.Labels).Concat(task.Labels.Select(l => data.Projects.GetValueOrDefault(l, l)))
            .Any(s => s.Contains(search, StringComparison.OrdinalIgnoreCase));

    internal static string DueText(string? due, DateTime today)
    {
        if (!DateTime.TryParseExact(due, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date))
            return due ?? "";
        if (date == today.Date) return "Today";
        if (date == today.Date.AddDays(1)) return "Tomorrow";
        return date.ToString(date.Year == today.Year ? "d MMM" : "d MMM yy", CultureInfo.InvariantCulture);
    }

    internal static IEnumerable<Item> Ordered(IEnumerable<Item> tasks, string today) =>
        tasks.Reverse().OrderBy(t => t.Status == "Done" ? 0 : Late(t, today) ? 1 : 2)
            .ThenByDescending(t => t.Status == "Done" ? t.Updated ?? t.Created : Late(t, today) ? t.Due : null,
                StringComparer.Ordinal)
            .ThenBy(t => t.Status == "Done" ? null : t.Due ?? "9999", StringComparer.Ordinal)
            .ThenByDescending(t => t.Priority == "high");

    internal record Group(string Name, string Color, int Total, Item[] Items);

    // Every nonempty group gets a slot before any group receives a second one.
    internal static IEnumerable<Group> Highlights(Item[] tasks, DateTime date)
    {
        var today = Day(date);
        string Bucket(Item t) => Late(t, today) ? "Overdue" : t.Due == today ? "Due today" : t.Status;
        var groups = Ordered(tasks.Where(t => t.Status != "Done"), today).ToLookup(Bucket);
        (string Name, string Color)[] order = [("Overdue", "Signal"), ("Due today", "Accent"),
            ("In Progress", "Accent"), ("Waiting", "MutedMic"), ("To Do", "Second")];
        var slots = new int[order.Length];
        for (int used = 0, round = 0; used < 6 && round < 6; round++)
            for (int i = 0; i < order.Length && used < 6; i++)
                if (groups[order[i].Name].Count() > round) { slots[i]++; used++; }
        for (int i = 0; i < order.Length; i++)
        {
            if (slots[i] == 0) continue;
            var (name, color) = order[i];
            yield return new(name, color, groups[name].Count(), groups[name].Take(slots[i]).ToArray());
        }
    }
}
