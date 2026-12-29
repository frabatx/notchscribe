#if WINDOWS
using System.Runtime.InteropServices;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;
using NAudio.Wasapi.CoreAudioApi.Interfaces;
using NAudio.Wave;

namespace Notchscribe.Desktop;

// NAudio exposes the capture client, but its ActivateAsync overload does not
// pass AUDIOCLIENT_ACTIVATION_PARAMS to the virtual process-loopback device.
internal sealed class WindowsProcessAudio : IWaveIn
{
    [StructLayout(LayoutKind.Sequential)]
    struct Activation { public int Type, Pid, Mode; }
    [StructLayout(LayoutKind.Sequential)]
    struct Variant { public long Type; public int Size; public nint Data; }
    [DllImport("Mmdevapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true, PreserveSig = false)]
    static extern void ActivateAudioInterfaceAsync(string device, in Guid iid, in Variant parameters,
        IActivateAudioInterfaceCompletionHandler callback, out IActivateAudioInterfaceAsyncOperation operation);

    [ComVisible(true), ClassInterface(ClassInterfaceType.None)]
    sealed class Completion : IActivateAudioInterfaceCompletionHandler
    {
        internal readonly TaskCompletionSource<IAudioClient> Result = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public void ActivateCompleted(IActivateAudioInterfaceAsyncOperation operation)
        {
            try
            {
                operation.GetActivateResult(out var hr, out object instance);
                Marshal.ThrowExceptionForHR(hr);
                if (!Result.TrySetResult((IAudioClient)instance)) Marshal.ReleaseComObject(instance);
            }
            catch (Exception ex) { Result.TrySetException(ex); }
        }
    }

    internal static async Task<IWaveIn> Open(WindowsTarget target)
    {
        target.Resolve();
        int size = Marshal.SizeOf<Activation>();
        var blob = new Variant { Type = 65, Size = size, Data = Marshal.AllocHGlobal(size) }; // VT_BLOB
        try
        {
            // PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE = 0.
            Marshal.StructureToPtr(new Activation { Type = 1, Pid = target.Pid, Mode = 0 }, blob.Data, false);
            var callback = new Completion();
            ActivateAudioInterfaceAsync(@"VAD\Process_Loopback", typeof(IAudioClient).GUID, blob, callback, out var operation);
            try
            {
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
                using var registration = timeout.Token.Register(() => callback.Result.TrySetCanceled());
                return new WindowsProcessAudio(new AudioClient(await callback.Result.Task.ConfigureAwait(false)), target);
            }
            finally { Marshal.ReleaseComObject(operation); }
        }
        finally { Marshal.FreeHGlobal(blob.Data); }
    }

    readonly AudioClient client;
    readonly WindowsTarget target;
    readonly AutoResetEvent ready = new(false);
    volatile bool running;
    Task? reader;
    public WaveFormat WaveFormat { get; set; } = new(WindowsTrack.Rate, 16, 1);
    public event EventHandler<WaveInEventArgs>? DataAvailable;
    public event EventHandler<StoppedEventArgs>? RecordingStopped;

    WindowsProcessAudio(AudioClient client, WindowsTarget target)
    {
        this.client = client;
        this.target = target;
        try
        {
            client.Initialize(AudioClientShareMode.Shared, AudioClientStreamFlags.Loopback |
                AudioClientStreamFlags.EventCallback | AudioClientStreamFlags.AutoConvertPcm |
                AudioClientStreamFlags.SrcDefaultQuality, 0, 0, WaveFormat, Guid.Empty);
            client.SetEventHandle(ready.SafeWaitHandle.DangerousGetHandle());
        }
        catch { Dispose(); throw; }
    }

    public void StartRecording()
    {
        target.Resolve();
        client.Start();
        running = true;
        reader = Task.Factory.StartNew(Read, TaskCreationOptions.LongRunning);
    }

    void Read()
    {
        Exception? error = null;
        try
        {
            var input = client.AudioCaptureClient;
            byte[] buffer = [];
            while (running)
            {
                ready.WaitOne(250);
                while (running && input.GetNextPacketSize() > 0)
                {
                    var ptr = input.GetBuffer(out int frames, out var flags);
                    int count = frames * WaveFormat.BlockAlign;
                    try
                    {
                        if (buffer.Length < count) buffer = new byte[count];
                        if ((flags & AudioClientBufferFlags.Silent) != 0) Array.Clear(buffer, 0, count);
                        else Marshal.Copy(ptr, buffer, 0, count);
                    }
                    finally { input.ReleaseBuffer(frames); }
                    DataAvailable?.Invoke(this, new WaveInEventArgs(buffer, count));
                }
            }
        }
        catch (Exception ex) { error = ex; }
        finally
        {
            running = false;
            try { client.Stop(); } catch (Exception ex) { error ??= ex; }
            RecordingStopped?.Invoke(this, new StoppedEventArgs(error));
        }
    }

    public void StopRecording()
    {
        running = false;
        ready.Set();
        reader?.GetAwaiter().GetResult();
    }

    public void Dispose()
    {
        StopRecording();
        ready.Dispose();
        client.Dispose();
    }
}
#endif
