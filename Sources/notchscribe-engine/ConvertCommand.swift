import EngineCore
import Foundation

/// `notchscribe-engine convert`: brings the calls (note, transcript, pictures) from one place to another, always as
/// a copy: an Obsidian vault, a plain Markdown folder, a Notion database. The folders default to the app's notes
/// folder; Notion to the app's database, with the integration's secret in NOTCHSCRIBE_NOTION_TOKEN (the app keeps
/// it in its keychain: from the app, Settings › Notes).
func runConvertCommand(_ args: [String]) async throws {
    let usage = "usage: notchscribe-engine convert --from obsidian|folder|notion --to obsidian|folder|notion "
        + "[--source FOLDER] [--destination FOLDER] [--dry-run] [--max N] [--only TITLE|PAGE]"
    var from: String?, to: String?, origin: String?, destination: String?, max: Int?, only: String?
    var register = TransferRegister.defaultURL
    var dryRun = false
    var index = 0
    // An option's value, or the command stops here, before doing anything: `--max --dry-run` must never take the
    // dry run's flag as the number and bring everything for real
    func value(_ option: String) -> String {
        guard index + 1 < args.count, !args[index + 1].hasPrefix("--"), !args[index + 1].isEmpty else {
            print("\(option) needs a value.\n" + usage)
            exit(2)
        }
        index += 1
        return args[index]
    }
    while index < args.count {
        switch args[index] {
        case "--from": from = value("--from")
        case "--to": to = value("--to")
        case "--source": origin = value("--source")
        case "--destination": destination = value("--destination")
        case "--max":
            let text = value("--max")
            guard let number = Int(text), number > 0 else {
                print("--max needs a number above zero, not \"\(text)\".\n" + usage)
                exit(2)
            }
            max = number
        case "--only":
            // Blank is no pick at all: it stops here, it never brings every call
            let text = value("--only").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                print("--only needs a title or a page, not a blank value.\n" + usage)
                exit(2)
            }
            only = text
        case "--log": register = UserFolders.current.location(value("--log"))
        case "--dry-run": dryRun = true
        default: print(usage); exit(2)
        }
        index += 1
    }
    let settings = SharedSettings.load()
    let json = (try? Data(contentsOf: SharedSettings.file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    let token = ProcessInfo.processInfo.environment["NOTCHSCRIBE_NOTION_TOKEN"].flatMap { $0.isEmpty ? nil : $0 }
    func place(_ kind: String?, folder: String?) -> TransferPlace? {
        let url = folder.map { UserFolders.current.location($0) } ?? settings.notes
        switch kind {
        case "obsidian": return .folder(url, plain: false)
        case "folder", "cartella": return .folder(url, plain: true)
        case "notion": return (json["notionDataSource"] as? String).map(TransferPlace.notion)
        default: return nil
        }
    }
    guard let source = place(from, folder: origin), let target = place(to, folder: destination) else {
        print(usage + "\nWith Notion you need the database chosen in the app (Settings › Notes).")
        exit(2)
    }
    if source == target { print("Source and destination are the same place."); exit(2) }
    if (from == "notion" || to == "notion") && token == nil {
        print("Notion needs the integration's secret in NOTCHSCRIBE_NOTION_TOKEN (or use the app: Settings › Notes).")
        exit(2)
    }
    // The folders' map says where the projects' notes and transcripts go
    var map = ProjectMap(projects: [])
    for case .folder(let url, _) in [source, target] { if let found = ProjectMap.load(vault: url) { map = found; break } }
    var attachments = settings.images
    var inbox = settings.notesWithoutProject
    if case .folder(let url, _) = target {
        attachments = SharedSettings.images(nil, in: url)
        inbox = SharedSettings.inbox(nil, in: url)
    }
    print("From: \(source.name)\nTo:   \(target.name)\(only.map { "\nOnly: \($0)" } ?? "")\(dryRun ? "\n(dry run: counting only)" : "")")
    let result = try await transferCalls(
        from: source, to: target, client: token.map(NotionClient.init(token:)), map: map, attachments: attachments,
        inbox: inbox, recorder: settings.name, register: register, dryRun: dryRun, limit: max, only: only,
        folders: FolderChoices.load(from: notchscribeSupportFolder.appendingPathComponent("cartelle-note.json")),
        language: NoteLanguage.load()
    ) { state in
        if let current = state.current { print("  [\(state.done + 1)/\(state.total - state.skipped)] \(current)") }
    }
    print("Calls found: \(result.total); brought before: \(result.skipped); brought now: \(result.done)")
    for failure in result.failed { print("  ⚠️ \(failure)") }
}
