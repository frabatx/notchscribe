using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace Notchscribe.Desktop;

// An HWND or PID alone can be reused after a meeting. Never restore by title
// or executable name, and never write a window title to source history.
internal readonly record struct WindowsTarget(int Pid, long Started, nint Window)
{
    internal string Id => Window == 0 ? $"app:{Pid}:{Started}" : $"window:{Pid}:{Started}:{Window}";
    internal static bool Supported => OperatingSystem.IsWindowsVersionAtLeast(10, 0, 20348);

    internal static WindowsTarget? Parse(string source)
    {
        if (source == "audio" || source.StartsWith("screen:", StringComparison.Ordinal)) return null;
        var fields = source.Split(':');
        if (fields.Length is 3 or 4 && int.TryParse(fields[1], out int pid) && pid > 0 &&
            long.TryParse(fields[2], out long started) && started > 0)
        {
            if (fields is ["app", _, _]) return new(pid, started, 0);
            if (fields is ["window", _, _, _] && nint.TryParse(fields[3], out var h) && h != 0)
                return new(pid, started, h);
        }
        throw new InvalidDataException("Unknown capture source.");
    }

    delegate bool Visit(nint window, nint data);
    [DllImport("user32.dll")] static extern bool EnumWindows(Visit visit, nint data);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(nint window);
    [DllImport("user32.dll")] static extern bool IsIconic(nint window);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint window, out int pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetWindowText(nint window, StringBuilder text, int length);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(nint window, int key, out int value, int size);

    static bool Visible(nint h) => IsWindowVisible(h) && !IsIconic(h) &&
        DwmGetWindowAttribute(h, 14, out var cloaked, sizeof(int)) == 0 && cloaked == 0;

    static string Title(nint h)
    {
        var text = new StringBuilder(160);
        GetWindowText(h, text, text.Capacity);
        return text.ToString().ReplaceLineEndings(" ").Trim();
    }

    internal static Device[] List()
    {
        if (!Supported) return [];
        var items = new Dictionary<string, Device>();
        EnumWindows((h, _) =>
        {
            GetWindowThreadProcessId(h, out int pid);
            if (pid <= 0 || pid == Environment.ProcessId || !Visible(h)) return true;
            string title = Title(h);
            if (title.Length == 0 || title == "Program Manager") return true;
            try
            {
                using var process = Process.GetProcessById(pid);
                var target = new WindowsTarget(pid, process.StartTime.ToUniversalTime().Ticks, h);
                var app = target with { Window = 0 };
                string name = process.ProcessName;
                items.TryAdd(app.Id, new(app.Id, $"{name} · {pid}"));
                items.Add(target.Id, new(target.Id, $"{name} · {title}"));
            }
            catch (Exception e) when (e is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception)
            { /* Closed or inaccessible windows are not choices. */ }
            return true;
        }, 0);
        return items.Values.OrderBy(d => d.label, StringComparer.CurrentCultureIgnoreCase).ToArray();
    }

    internal nint Resolve()
    {
        if (!Supported || Pid == Environment.ProcessId) throw new PlatformNotSupportedException();
        using var process = Process.GetProcessById(Pid);
        if (process.StartTime.ToUniversalTime().Ticks != Started || process.HasExited) throw new InvalidOperationException();
        nint selected = Window;
        if (selected == 0)
        {
            // EnumWindows visits top-level windows in Z order. An app selection
            // follows only its own front window, even when another app covers it.
            int owner = Pid;
            EnumWindows((h, _) =>
            {
                GetWindowThreadProcessId(h, out int pid);
                if (pid != owner || !Visible(h) || Title(h).Length == 0) return true;
                selected = h;
                return false;
            }, 0);
        }
        GetWindowThreadProcessId(selected, out int actual);
        if (actual != Pid || !Visible(selected) || process.HasExited) throw new InvalidOperationException();
        return selected;
    }
}
