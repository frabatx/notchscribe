import EngineCore

/// How the panel speaks of the destination
extension NoteDestination {
    var saveTitle: String {
        switch self {
        case .obsidian: "Save to Obsidian"
        case .folder: "Save to folder"
        case .notion: "Save to Notion"
        }
    }

    var savedTitle: String {
        switch self {
        case .obsidian: "Note saved to Obsidian"
        case .folder: "Note saved"
        case .notion: "Note saved to Notion"
        }
    }

    var openTitle: String {
        switch self {
        case .obsidian: "Open in Obsidian"
        case .folder: "Open the note"
        case .notion: "Open in Notion"
        }
    }
}
