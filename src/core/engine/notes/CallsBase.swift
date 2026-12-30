import Foundation

/// A view over approved notes, including older Italian vaults. The user owns it after creation.
public enum CallsBase {
    public static let filename = "Calls.base"

    static let template = """
    filters:
      and:
        - 'file.ext == "md"'
        - '!file.folder.split("/").contains("00_Transcriptions")'
        - or:
            - 'note.transcript'
            - 'note.trascrizione'
            - 'note.notchscribe == "meeting"'
    formulas:
      day: 'if(note.date, note.date, note.data)'
      projectName: 'if(note.project, note.project, note.progetto)'
      people: 'if(note.participants, note.participants, note.partecipanti)'
      source: 'if(note.transcript, note.transcript, note.trascrizione)'
    properties:
      file.name:
        displayName: Call
      formula.day:
        displayName: Date
      formula.projectName:
        displayName: Project
      formula.people:
        displayName: Participants
      formula.source:
        displayName: Transcript
    views:
      - type: table
        name: All calls
        order: [file.name, formula.day, formula.projectName, formula.people, formula.source]
        sort:
          - property: formula.day
            direction: DESC
      - type: table
        name: By project
        groupBy:
          property: formula.projectName
          direction: ASC
        order: [file.name, formula.day, formula.people, formula.source]
        sort:
          - property: formula.day
            direction: DESC
      - type: table
        name: No project
        filters:
          and:
            - '!formula.projectName'
        order: [file.name, formula.day, formula.people, formula.source]
        sort:
          - property: formula.day
            direction: DESC

    """

    /// Never replace a custom Base, including when two saves finish together.
    @discardableResult
    public static func create(in vault: URL) throws -> Bool {
        let file = vault.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: file.path) { return false }
        do {
            try Data(template.utf8).write(to: file, options: .withoutOverwriting)
            return true
        } catch CocoaError.fileWriteFileExists { return false }
    }

    /// The note is already saved. A read-only vault root must not cause a second save.
    static func afterSave(in root: URL, plain: Bool) {
        if !plain { _ = try? create(in: root) }
    }
}
