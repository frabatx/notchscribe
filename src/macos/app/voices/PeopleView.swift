import ApplicationCore
import EngineCore
import SwiftUI

/// The people in the voice library: how often and when they were heard, with their name to fix or their voice to forget.
struct PeopleView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.voiceGroups.isEmpty { toRecognize }
            if model.people.isEmpty {
                Text("No voices in the library yet. It fills up by itself with the calls where the screen gives a sure name.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text(model.people.count == 1 ? "1 person recognized by voice" : "\(model.people.count) people recognized by voice")
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.people, id: \.name) { person in
                            row(person)
                            Divider()
                        }
                    }
                }
                .frame(height: min(CGFloat(model.people.count) * 46, 322))
                .padding(.horizontal, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }
            if !model.nameCorrections.isEmpty {
                Text("Fixed names: " + model.nameCorrections.sorted { $0.key < $1.key }.map { "\($0.key) → \($0.value)" }
                    .joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            Text("Voiceprints stay only on this Mac. If Teams spells a name wrong, fix it: "
                + "the next transcripts will use the right one.")
                .font(.caption2).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            model.refreshPeople()
            model.refreshVoiceGroups()
        }
    }

    /// Every voice still without a name, of all the recordings made with the voice library, the alike ones together.
    private var toRecognize: some View {
        VStack(alignment: .leading, spacing: 6) {
            let count = model.voiceGroups.count
            Text(count == 1 ? "1 voice to recognize" : "\(count) voices to recognize")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.voiceGroups) { group in
                        VoiceGroupRow(model: model, group: group, canIgnore: true).padding(.vertical, 5)
                        Divider()
                    }
                }
            }
            .frame(height: min(CGFloat(count) * 66, 330))
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            Text("Listen with ▶︎ and tell me who they are: the name goes in every transcript where they're heard, and I learn the voice.")
                .font(.caption2).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ person: KnownVoice) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name).font(.callout.bold()).lineLimit(1)
                Text(summary(person)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { model.renameVoice(person.name) } label: { Image(systemName: "pencil") }
                .buttonStyle(.borderless).help("Fix the name, or merge it with another person")
            Button { model.forgetVoice(person.name) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).help("Forget this person's voice")
        }
        .padding(.vertical, 6)
    }

    /// "4 calls · last on 10/27 · 32 min of speech · also from the microphone"
    private func summary(_ person: KnownVoice) -> String {
        let count = person.prints.count
        var parts = [count >= VoiceLibrary.maxPrints ? "\(count) or more calls" : count == 1 ? "1 call" : "\(count) calls"]
        if let last = person.prints.map(\.date).max(), let day = shortDay(last) { parts.append("last on \(day)") }
        let minutes = Int((person.prints.reduce(0) { $0 + $1.seconds } / 60).rounded())
        parts.append("\(max(minutes, 1)) min of speech")
        if person.prints.contains(where: { $0.kind == .microphone }) { parts.append("also from the microphone") }
        return parts.joined(separator: " · ")
    }
}

/// A voice without a name, or several that sound like the same person: what it said, where it was heard, ▶︎ to hear
/// it, "Who's this?" to name it everywhere.
struct VoiceGroupRow: View {
    @ObservedObject var model: AppModel
    let group: VoiceGroup
    /// The recording shown: its voices go by their "Voice N", the others by when they were recorded
    var here: URL?
    var canIgnore = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: group.onMicrophone ? "mic.fill" : "phone.fill")
                .foregroundStyle(.tertiary)
                .help(group.onMicrophone ? "In your microphone" : "In the call")
            VStack(alignment: .leading, spacing: 1) {
                let duration = Text(" · \(minutes) min").foregroundColor(.secondary)
                Text("\(Text(title).bold())\(duration)").lineLimit(1)
                if !group.sample.isEmpty { Text("«\(group.sample)»").foregroundStyle(.secondary).lineLimit(1) }
                if let detail { Text(detail).font(.caption).foregroundStyle(.tertiary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            let playing = model.playingVoice == group.id
            if playing, let at = model.playingAt { Text(at).monospacedDigit().foregroundStyle(.secondary) }
            Button { model.playVoices(group) } label: {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill").font(.title3)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.tint)
            .disabled(!group.voices.contains { !$0.clips.isEmpty })
            .help("Play a clip (up to 10 seconds), taking each recording in turn; click again to stop it")
            Button("Who's this?") { model.nameVoices(group) }
            if canIgnore {
                Button { model.ignoreVoices(group) } label: { Image(systemName: "eye.slash") }
                    .buttonStyle(.borderless)
                    .help("Don't suggest it again and delete its voiceprint (noise, or someone not to name): it stays “Voice N” in the transcripts")
            }
        }
        .font(.callout)
    }

    /// "Voice 1 and Voice 3" in the recording shown; elsewhere "Voice 2 · 11/2 10:53", or how many recordings
    private var title: String {
        let own = group.voices.filter { $0.folder == here }.map(\.shownAs)
        if !own.isEmpty { return own.joined(separator: " and ") }
        let count = group.recordings.count
        if count == 1, let voice = group.voices.first {
            return group.voices.count == 1 ? "\(voice.shownAs) · \(VoiceGroup.when(voice.folder))"
                : "\(group.voices.count) similar voices · \(VoiceGroup.when(voice.folder))"
        }
        return "In \(count) recordings"
    }

    /// In the recording shown, its own minutes; elsewhere all of them
    private var minutes: String {
        let voices = here.map { folder in group.voices.filter { $0.folder == folder } } ?? group.voices
        return String(format: "%.1f", voices.reduce(0) { $0 + $1.minutes })
    }

    /// Where else it was heard, and whom it sounds a bit like
    private var detail: String? {
        var parts: [String] = []
        let others = group.recordings.filter { $0 != here }
        if here == nil, others.count > 1 {
            parts.append(others.prefix(3).map(VoiceGroup.when).joined(separator: ", ") + (others.count > 3 ? "…" : ""))
        } else if here != nil, !others.isEmpty {
            parts.append(others.count == 1 ? "also in the recording of \(VoiceGroup.when(others[0]))"
                         : "also in \(others.count) other recordings")
        }
        if let resembles = group.resembles { parts.append("sounds a bit like \(resembles)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
