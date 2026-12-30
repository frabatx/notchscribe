using System.Runtime.InteropServices;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;

namespace Notchscribe.Desktop;

public partial class RecordView
{
    [DllImport("StudioMenu")]
    static extern int studio_call_ended(int reset);

    internal bool StopOnEnd;
    WindowsCallWatch? watcher;
    int? stopAt;

    void ResetWatch()
    {
        CancelCountdown();
        if (OperatingSystem.IsMacOS()) studio_call_ended(1);
        else watcher = new();
    }

    void CancelCountdown()
    {
        stopAt = null;
        StopCountdown.IsVisible = false;
    }

    void CheckCall()
    {
        if (stopAt == null)
        {
            if (!(OperatingSystem.IsMacOS() ? studio_call_ended(0) == 1 : watcher?.Ended(seconds) == true)) return;
            stopAt = seconds + 10;
            StopCountdown.IsVisible = true;
            Attention?.Invoke();
        }
        if (seconds >= stopAt) { CancelCountdown(); FinishRecording(false); }
        else CountdownText.Text = $"Call ended · stopping in {stopAt - seconds}s";
    }
}

// Same hold and disconnect grace periods as EngineCore.CallEndWatch.
// Ignore our own capture sessions and don't infer a hangup from a device error.
internal sealed class WindowsCallWatch
{
    readonly Dictionary<uint, int> first = [];
    readonly HashSet<uint> calls = [];
    int? left;

    internal bool Ended(int now)
    {
        var active = new HashSet<uint>();
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            var inputs = enumerator.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active);
            if (inputs.Count == 0) return false;
            foreach (var endpoint in inputs)
            using (endpoint)
            {
                var sessions = endpoint.AudioSessionManager.Sessions;
                for (int i = 0; i < sessions.Count; i++)
                {
                    using var session = sessions[i];
                    if (session.State != AudioSessionState.AudioSessionStateActive) continue;
                    uint id = session.GetProcessID;
                    if (id > 0 && id != Environment.ProcessId) active.Add(id);
                }
            }
        }
        catch (Exception) { left = null; return false; }
        return Update(active, now);
    }

    internal bool Update(HashSet<uint> active, int now)
    {
        foreach (var id in first.Keys.Where(id => !active.Contains(id)).ToArray()) first.Remove(id);
        foreach (uint id in active)
        {
            first.TryAdd(id, now);
            if (now - first[id] >= 20) calls.Add(id);
        }
        if (calls.Count == 0 || calls.Overlaps(active)) { left = null; return false; }
        left ??= now;
        if (now - left < 6) return false;
        calls.Clear();
        left = null;
        return true;
    }
}
