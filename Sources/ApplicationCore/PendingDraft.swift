import EngineCore
import Foundation

/// A draft written and not yet saved or discarded. Its files stay in the recording: it survives a restart.
package struct PendingDraft: Identifiable, Equatable {
    package let folder: URL
    package var draft: NoteDraft
    package var date: Date
    package var id: URL { folder }
    /// The note's name without its leading date (the line below says when it was recorded)
    package var title: String {
        let name = ((draft.target as NSString).lastPathComponent as NSString).deletingPathExtension
        return name.replacingOccurrences(of: #"^\d{4}-\d{2}-\d{2}( -)? "#, with: "", options: .regularExpression)
    }

    package init(folder: URL, draft: NoteDraft, date: Date) {
        self.folder = folder
        self.draft = draft
        self.date = date
    }

    /// The drafts of the last two weeks still without an answer (saved or discarded), from the recordings' folders.
    package static func load(in root: URL, notes vault: URL, now: Date = Date()) -> [PendingDraft] {
        let since = now.addingTimeInterval(-14 * 86_400)
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder -> PendingDraft? in
            let plan = folder.appendingPathComponent("nota-bozza.json")
            guard let date = (try? plan.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  date > since, !NoteDraft.hasDecision(in: MeetingPackage(folder: folder)),
                  let draft = NoteDraft.load(from: MeetingPackage(folder: folder)),
                  // Saved before the app kept track of the answers: the note is already in the vault
                  !FileManager.default.fileExists(atPath: draft.noteURL(notes: vault).path)
            else { return nil }
            return PendingDraft(folder: folder, draft: draft, date: date)
        }
        .sorted { $0.date > $1.date }
    }
}
