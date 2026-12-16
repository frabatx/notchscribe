import EngineCore
import SwiftUI

/// "Media": what is recorded, as a picture and in words, from which screen or app and which microphone, and how
/// loud they are. Before recording it shows what the choice would record; while recording, what is being
/// recorded, and a new choice switches the recording without stopping it.
struct MediaView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var media: MediaMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Media").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { model.showsPreview.toggle() } label: {
                    Label(model.showsPreview ? "Hide preview" : "Show preview",
                          systemImage: model.showsPreview ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.borderless).font(.caption)
            }
            if model.showsPreview { preview }
            Text(whatIsRecorded)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Picker("Screen or app", selection: Binding(
                    get: { model.selectedSource?.id ?? "" },
                    set: { id in if let source = model.sources.first(where: { $0.id == id }) { model.select(source: source) } }
                )) {
                    // What is remembered but not there now (Teams closed, the window gone)
                    if model.selectedSource == nil { Text("\(model.recordingPreset.source.label): not open right now").tag("") }
                    ForEach(model.sources) { Text($0.label).tag($0.id) }
                }
                Button { Task { await model.refreshSources() } } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh the list of apps, windows and screens")
            }
            HStack {
                Picker("Microphone", selection: Binding(
                    // One not connected shows as the default, the one really used (the note below says why)
                    get: { model.recordingPreset.microphoneID.flatMap { id in model.microphones.contains { $0.id == id } ? id : nil } ?? "" },
                    set: { model.select(microphoneID: $0.isEmpty ? nil : $0) }
                )) {
                    Text("Mac default\(model.services.devices.name(of: model.services.devices.microphoneID(nil)).map { " (\($0))" } ?? "")").tag("")
                    ForEach(model.microphones) { Text($0.name).tag($0.id) }
                }
                Spacer(minLength: 0)
                LevelMeter(level: media.microphoneLevel, off: model.microphoneOff)
                if !model.isRecording {
                    Button(media.testingMicrophone ? "Stop" : "Test") { model.toggleMicrophoneTest() }
                        .help("Listens to the microphone for 20 seconds: speak and see if the bar moves. Nothing is saved")
                }
            }
            if let note = model.microphoneNote {
                // A click hides it: once seen, it should not stay there
                Button { model.hideMicrophoneNote() } label: {
                    Label(note, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .help(model.microphoneNoteDetail)
            }
            if model.isRecording {
                HStack {
                    Text("Call audio").foregroundStyle(.secondary)
                    Spacer()
                    LevelMeter(level: media.callLevel)
                }
                .font(.callout)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    /// Always the same height for a source, so the panel does not jump when the picture arrives.
    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08))
            if model.recordingPreset.source == .audio {
                Label("Audio only: no picture", systemImage: "waveform").foregroundStyle(.secondary)
            } else if let image = media.preview {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .padding(4)
            } else if let problem = media.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).multilineTextAlignment(.center).padding(12)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity)
        .frame(height: model.recordingPreset.source == .audio ? 44 : 190)
        .help(model.isRecording ? "The last picture recorded" : "What it would record, right now")
    }

    /// The choice in words: what goes in the picture and which sound is recorded.
    private var whatIsRecorded: String {
        let preset = model.recordingPreset
        let label = model.selectedSource?.label ?? preset.source.label
        let picture = switch preset.source {
        case .teams: "Teams' windows, even when other windows cover them, and the call's audio."
        case .app: "The windows of \(label.replacingOccurrences(of: "App: ", with: "")) and only its audio: the rest of the Mac stays out."
        case .window: "Only the window “\(preset.windowTitle ?? "")”, even when covered, and its app's audio."
        case .display: "The whole screen (not this panel) and all the Mac's audio."
        case .audio: "No picture: the microphone and all the Mac's audio."
        }
        let microphone = model.services.devices.name(of: model.services.devices.microphoneID(preset.microphoneID))
        return picture + " Your voice from the \(microphone.map { "“\($0)” microphone" } ?? "Mac's default microphone")."
            + (model.isRecording ? " If you change it here, the recording goes on with the new choice." : "")
    }
}

/// A bar that fills with the sound: green, orange when it is close to saturating, grey when the microphone is off.
struct LevelMeter: View {
    let level: Float
    var off = false

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.12))
            Capsule()
                .fill(off ? Color.secondary : level > 0.92 ? Color.orange : Color.green)
                .frame(width: 90 * CGFloat(off ? 0 : level))
        }
        .frame(width: 90, height: 6)
        .animation(.linear(duration: 0.1), value: level)
        .help(off ? "Microphone muted" : "How loud the sound is")
    }
}
