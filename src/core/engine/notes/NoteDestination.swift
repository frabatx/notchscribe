import Foundation

/// Where the notes of the calls go. The draft is always written the same way (Markdown in Obsidian's style, in the
/// recording's folder); the destination decides what happens when the user saves it.
public enum NoteDestination: String, CaseIterable, Sendable {
    /// A vault: links `[[…]]`, pictures `![[…]]` found by name, YAML properties for its views
    case obsidian
    /// A folder of plain Markdown, for any editor: relative links `[…](….md)` and pictures `![…](….jpg)`
    case folder = "cartella"
    /// A Notion database, written by the app through an integration: a page per note, the project as a property
    case notion

    /// nil or unknown: Obsidian, as before there was a choice
    public init(setting: String?) {
        self = setting.flatMap(NoteDestination.init(rawValue:)) ?? .obsidian
    }

    public var name: String {
        switch self {
        case .obsidian: return "Obsidian"
        case .folder: return "Markdown folder"
        case .notion: return "Notion"
        }
    }

    /// The notes are files in Markdown without Obsidian's own syntax
    public var isPlain: Bool { self == .folder }
    /// The notes are files in the notes folder (not pages of a service)
    public var isFolder: Bool { self != .notion }
}
