import AppKit
import ApplicationCore
import EngineCore
import EngineMac
import Foundation

/// The Notion integration's secret, for the notes that go to Notion: kept in the keychain, never in settings.json.
enum NotionToken {

    /// As Notion gives it: "ntn_…" (or "secret_…" for the older ones), with no spaces
    static func looksValid(_ token: String) -> Bool {
        (token.hasPrefix("ntn_") || token.hasPrefix("secret_")) && token.count > 20 && !token.contains(where: \.isWhitespace)
    }
}

/// What the settings window shows of Notion.
struct NotionState: Equatable {
    struct Database: Equatable, Hashable {
        var id: String
        var name: String
    }

    /// "notchscribe in Lavoro": the secret works
    var account: String?
    var problem: String?
    var databases: [Database] = []
    /// The chosen database's properties
    var schema: NotionSchema?
    /// The projects a note can go under: the pages of the projects' database, or the options of the project column
    var projects: [String] = []
    /// The pages the integration sees: where the guide can build the structure
    var pages: [Page] = []
    /// The structure notchscribe proposes, when it is already there: its "Call" data source
    var structure: String?
    var checking = false

    struct Page: Equatable, Hashable {
        var id: String
        var title: String
    }
}

extension AppModel {
    /// Reads again what Notion says: the integration, the databases it sees, the chosen one's properties.
    func refreshNotion() {
        guard !offline else { return }
        guard let client = services.notionClient else {
            notion = NotionState()
            return
        }
        notion.checking = true
        let chosen = settings.notionDataSource
        Task {
            var state = NotionState()
            do {
                state.account = try await client.me()
                state.databases = try await client.dataSources().map { NotionState.Database(id: $0.id, name: $0.name) }
                state.pages = try await NotionStructure.pages(client).map { NotionState.Page(id: $0.id, title: $0.title) }
                if state.databases.contains(where: { NotionStructure.isCalls($0.name) }) { state.structure = try await NotionStructure.existing(client) }
                if let chosen {
                    let schema = try await client.schema(of: chosen)
                    state.schema = schema
                    if let projects = schema.related("progetto") {
                        state.projects = try await client.titles(in: projects)
                    } else {
                        state.projects = schema.projects
                    }
                }
            } catch {
                state.problem = error.localizedDescription
            }
            notion = state
            // The structure notchscribe proposes (Calls, Projects, People, Decisions): its "Calls" chosen by itself
            if chosen == nil, let call = state.databases.first(where: { NotionStructure.isCalls($0.name) }) {
                chooseNotionDatabase(call.id)
                return
            }
            // A database renamed in Notion: the new name
            if let chosen, let name = state.databases.first(where: { $0.id == chosen })?.name, name != settings.notionDataSourceName {
                change { $0.notionDataSourceName = name }
            }
        }
    }

    /// The notes go to Notion: without the integration's secret it is asked first.
    func chooseDestination(_ destination: NoteDestination) {
        change { $0.noteDestination = destination == .obsidian ? nil : destination.rawValue }
        AppLog.write("notes go to: \(destination.name)")
        if destination == .notion {
            if services.notion.exists { refreshNotion() } else { connectNotion() }
        }
    }

    func chooseNotionDatabase(_ id: String?) {
        let name = notion.databases.first { $0.id == id }?.name
        change {
            $0.notionDataSource = id
            $0.notionDataSourceName = name
        }
        AppLog.write("Notion database for the notes: \(name ?? "none")")
        refreshNotion()
    }

    /// Asks for the integration's secret (pasted by the user), checks it with Notion and keeps it in the keychain.
    func connectNotion() {
        let alert = NSAlert()
        alert.messageText = "Connect Notion"
        alert.informativeText = "1. At notion.so/profile/integrations create an internal integration (allowed to read, "
            + "insert and update content) and copy its “Internal Integration Secret”.\n"
            + "2. In Notion open the notes database, menu ••• › Connections, and add the integration.\n\n"
            + "Paste the secret here: it stays in the Mac's Keychain, not in the settings file."
        let field = NSSecureTextField(string: "")
        field.frame = NSRect(x: 0, y: 0, width: 420, height: 24)
        field.placeholderString = "ntn_…"
        alert.accessoryView = field
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let token = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard NotionToken.looksValid(token) else {
            notionAlert("This does not look like a Notion integration secret", "It starts with “ntn_”. Nothing was saved.")
            return
        }
        Task {
            let account: String
            do {
                account = try await NotionClient(token: token).me()
            } catch {
                AppLog.write("Notion integration not accepted: \(error.localizedDescription)")
                notionAlert("Notion does not accept this secret", "\(error.localizedDescription)\n\nNothing was saved.")
                return
            }
            do {
                try services.notion.save(token)
            } catch {
                notionAlert("Could not save the secret in the Keychain", error.localizedDescription)
                return
            }
            AppLog.write("Notion integration connected: \(account)")
            refreshNotion()
        }
    }

    /// Deletes the secret from the keychain (after asking); the notes go back to Obsidian if they went to Notion.
    func disconnectNotion() {
        let alert = NSAlert()
        alert.messageText = "Disconnect Notion?"
        alert.informativeText = "The secret will be deleted from the Mac's Keychain. Notes already on Notion stay where they are."
            + (settings.destination == .notion ? " The next notes go back to Obsidian." : "")
        alert.addButton(withTitle: "Disconnect")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try services.notion.remove()
        } catch {
            notionAlert("Could not remove the secret from the Keychain", error.localizedDescription)
            return
        }
        AppLog.write("Notion integration disconnected")
        if settings.destination == .notion { change { $0.noteDestination = nil } }
        notion = NotionState()
    }

    /// Builds Calls, Projects, People and Decisions in a page the integration sees, and sends the notes to Calls.
    /// When the structure is already there it is used, not built again.
    func buildNotionStructure(in page: String) async throws {
        guard let client = services.notionClient else { throw NotionError(status: 401, code: "", message: "") }
        var calls = try await NotionStructure.existing(client)
        if calls == nil { calls = try await NotionStructure.build(in: page, client: client) }
        guard let calls else { return }
        AppLog.write("Notion structure ready (\(NotionStructure.names.joined(separator: ", ")))")
        change {
            $0.noteDestination = NoteDestination.notion.rawValue
            $0.notionDataSource = calls
            $0.notionDataSourceName = NotionStructure.names[0]
        }
        refreshNotion()
    }

    /// Adds to the chosen database the properties a note fills (Data, Progetto, Partecipanti…) that it has not.
    func prepareNotionDatabase() {
        guard let client = services.notionClient, let id = settings.notionDataSource, let schema = notion.schema else { return }
        let missing = schema.missing
        notion.checking = true
        Task {
            do {
                try await client.addMissingProperties(to: id, schema: schema)
                AppLog.write("Notion database: added the properties \(missing.joined(separator: ", "))")
            } catch {
                notionAlert("Could not add the properties", error.localizedDescription)
            }
            refreshNotion()
        }
    }

    /// The draft as a page of the Notion database, with its pictures and its transcript.
    func saveDraftToNotion(_ draft: NoteDraft, folder: URL) {
        guard let client = services.notionClient else {
            warningForDraft = "Notion is not connected: Settings › Notes"
            return
        }
        guard let dataSource = settings.notionDataSource else {
            warningForDraft = "No Notion database chosen: choose it in Settings › Notes"
            return
        }
        savingNote = true

        let map = projectMap
        let recorder = settings.recorderName
        let language = settings.notesLanguage
        // The guide's example leaves the pages that were there as they were: its people are linked to the project
        // only if it made their page (taken away with it)
        let example = isExample(folder)
        Task {
            defer { savingNote = false }
            do {
                let saved = try await saveCallNoteToNotion(
                    draft.callNote, recording: MeetingPackage(folder: folder), client: client, dataSource: dataSource, map: map,
                    recorder: recorder, language: language, linkFoundPeople: !example)
                for problem in saved.problems { AppLog.write("Notion: \(problem)") }
                finishSaving(draft, folder: folder, note: saved.url, transcript: nil, createdPages: saved.created)
                if !saved.problems.isEmpty {
                    notify("Note saved to Notion, with problems", detail: saved.problems.joined(separator: "; "), folder: folder)
                }
            } catch {
                AppLog.write("note not saved to Notion: \(error.localizedDescription)")
                if reviewingDraft(in: folder) {
                    warningForDraft = "Could not save to Notion: \(error.localizedDescription)"
                } else {
                    notify("Could not save to Notion", detail: error.localizedDescription, folder: folder)
                }
            }
        }
    }

    private func notionAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }
}
