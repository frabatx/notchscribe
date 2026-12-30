namespace Notchscribe.Desktop;

// One device owns the tracks until it reports a terminal event, including while the panel is hidden.
internal interface IRecordingDevice
{
    event Action<string, string>? State;
    event Action<byte[]>? Frame;
    event Action<int, int>? Levels;
    event Action<TranscriptLine[]>? Captions;
    RecordingPreset? Preset { get; set; }
    long? AvailableBytes { get; }
    void Start(string source, string microphone, string locale, bool recognize);
    void Change(string source, string microphone);
    void CancelStart();
    void SetMuted(bool muted);
    void Mark(string text);
    void Finish(string points, bool discard);
    void ShowFolder();
}
