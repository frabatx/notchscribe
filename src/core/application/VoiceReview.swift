import EngineCore
import Foundation

/// Naming a speaker applies only to the same anonymous row the user listened to.
/// An approved note and the recording's consent flag are never changed here.
package enum VoiceReview {
    package static func checkedName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.count <= 120, name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              !name.contains("|"), !name.contains("*"),
              name.range(of: #"(?i)^(voice|voce)\s+\d+"#, options: .regularExpression) == nil
        else { throw ProjectIssue("Enter a name without line breaks, asterisks or vertical bars.") }
        return name
    }

    package static func name(_ voice: UnnamedVoice, as input: String) throws -> Bool {
        let name = try checkedName(input)
        let package = MeetingPackage(folder: voice.folder)
        let url = voice.folder.appendingPathComponent("transcript.md")
        let before = try String(contentsOf: url, encoding: .utf8)
        guard voiceTable(before)[voice.label] == voice.shownAs else {
            throw ProjectIssue("This speaker changed. Refresh the list and check the transcript.")
        }
        let text = namingVoice(before, label: voice.label, from: voice.shownAs, to: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        if !NoteDraft.hasDecision(in: package), let draft = NoteDraft.load(from: package) {
            let replaced = replacing(voice.shownAs, with: name, in: draft.markdown)
            if replaced != draft.markdown {
                try replaced.write(to: draft.draftURL, atomically: true, encoding: .utf8)
            }
        }
        return (try? package.readInfo().voiceLibrary) == true
    }

    static func replacing(_ anonymous: String, with name: String, in text: String) -> String {
        text.replacingOccurrences(of: #"(?<![\p{L}\d])"# + NSRegularExpression.escapedPattern(for: anonymous) + #"(?![\p{L}\d])"#,
                                  with: NSRegularExpression.escapedTemplate(for: name), options: .regularExpression)
    }
}
