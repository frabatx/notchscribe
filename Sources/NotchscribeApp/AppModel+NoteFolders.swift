import AppKit
import ApplicationCore
import EngineCore
import EngineMac

extension AppModel {
    /// The map of the notes folder, read now (it may have changed)
    var projectMap: ProjectMap { ProjectMap.load(vault: settings.notesFolder) ?? ProjectMap(projects: []) }

    /// The meetings a recording was in, from its Teams windows: what the folder choices are remembered by.
    private func meetings(of info: MeetingInfo) -> [String] {
        meetingTitles(fromWindowTitles: info.meetingWindowTitles)
    }

    private var folderChoicesURL: URL { settingsStore.folderChoicesURL }

    func noteContext(for package: MeetingPackage, info: MeetingInfo) -> Processing.NoteContext {
        Processing.noteContext(for: package, info: info, settings: settings, map: projectMap,
                               folderChoicesURL: folderChoicesURL, notionProjects: notion.projects, board: board)
    }

    /// Suggest this folder the next time we see the same meeting.
    func rememberFolder(_ path: String, for info: MeetingInfo, in recording: URL) {
        var choices = FolderChoices.load(from: folderChoicesURL)
        choices.record(meetings: meetings(of: info), folder: path, date: String(recording.lastPathComponent.prefix(10)))
        try? choices.save(to: folderChoicesURL)
    }

    func refreshDraftFolders() {
        guard case .review(let draft, _) = phase else { return }
        if settings.destination == .notion {
            // The "folders" are the database's projects
            draftProjectFolder = ""
            var projects = notion.projects
            if !draft.folder.isEmpty, !projects.contains(draft.folder) { projects.insert(draft.folder, at: 0) }
            draftFolders = projects
            draftFolderIsNew = false
            return
        }
        let base = projectFolder(ofNote: draft.target, map: projectMap)
        draftProjectFolder = base
        var folders = folderTree(in: settings.notesFolder, under: base, depth: 4)
        if !folders.contains(draft.folder) { folders.insert(draft.folder, at: 0) }
        draftFolders = folders
        var directory: ObjCBool = false
        let noteFolder = draft.noteURL(notes: settings.notesFolder).deletingLastPathComponent()
        draftFolderIsNew = !(FileManager.default.fileExists(atPath: noteFolder.path, isDirectory: &directory) && directory.boolValue)
    }

    /// The menu "Goes in": the note goes in that folder (same file name; created when saving if it does not exist),
    /// its tasks take the label of the project the folder is in. Nothing is written again by the assistant.
    func moveDraft(toFolder target: String) {
        guard case .review(let draft, let folder) = phase else { return }
        // The text as it is in the file (changed with "Open draft"?): writing the draft again must not undo it, nor
        // bring back a text emptied or deleted there
        let moved: NoteDraft
        do {
            moved = try draft.reloadingMarkdown().moved(toFolder: target, map: projectMap)
        } catch {
            warningForDraft = error.localizedDescription
            AppLog.write("draft not moved (\(folder.lastPathComponent)): \(error.localizedDescription)")
            return
        }
        guard moved.target != draft.target else { return }
        do {
            try moved.write(in: MeetingPackage(folder: folder))
        } catch {
            AppLog.write("draft not moved (\(folder.lastPathComponent)): \(error.localizedDescription)")
            return
        }
        phase = .review(moved, folder: folder)
        if let index = drafts.firstIndex(where: { MeetingPackage.sameFolder($0.folder, folder) }) { drafts[index].draft = moved }
        refreshDraftFolders()
        AppLog.write("draft moved: \(moved.target)")
    }

    /// "New folder…": a path written by hand (more levels at once are fine), made when the note is saved.
    func newFolderForDraft() {
        guard case .review(let draft, _) = phase else { return }
        let alert = NSAlert()
        alert.messageText = "Which folder should the note go in?"
        alert.informativeText = "A path inside the notes folder, even with several new levels: "
            + "missing folders are created when you save."
        let field = NSTextField(string: draft.folder + "/")
        field.frame = NSRect(x: 0, y: 0, width: 420, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Use this folder")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let path = cleanVaultPath(field.stringValue)
        guard !path.isEmpty else { return }
        moveDraft(toFolder: path)
    }

    /// "Ask for a new folder": the user says what it is ("the review of the login form, make me a structure for
    /// the epics") and the assistant proposes a folder (existing or new) in the project's style.
    func askFolderForDraft() {
        guard case .review(let draft, let folder) = phase else { return }
        let assistant = services.processing.assistant(for: settings.assistant).name
        let alert = NSAlert()
        alert.messageText = "Which folder do you want? \(assistant) will suggest one"
        alert.informativeText = "Say what this note is about or how you want to organize the folders, "
            + "for example “it's the review of the login form: make me a folder for the epics”."
        let field = NSTextField(string: "")
        field.frame = NSRect(x: 0, y: 0, width: 420, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Ask")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let wish = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wish.isEmpty else { return }
        let base = draftProjectFolder
        let tree = folderTree(in: settings.notesFolder, under: base, depth: 4, limit: 80)
        let prompt = """
            A meeting note has to go in a folder of Markdown notes. Answer with ONE line only: the folder's path, \
            relative to the notes folder, with no other text.
            Note: «\(draft.fileName)». Start of the note:
            \(String(draft.markdown.prefix(1500)))
            Project folder: \(base.isEmpty ? "(the notes folder itself)" : base). Its folders now:
            \(tree.joined(separator: "\n"))
            What the user wants: «\(wish)».
            Propose the folder (an existing one, or a new one, even several levels deep) inside the project folder, with \
            names in the style of the nearby folders (for example «NN - Name»). Write the names of new folders in \
            \(settings.notesLanguage.name). Never `\(transcriptionsFolderName)`.
            """
        askingFolder = true
        Task {
            defer { askingFolder = false }
            do {
                let answer = try await services.processing.ask(prompt, secret: services.anthropic, model: "sonnet", timeout: 120, assistant: settings.assistant)
                let path = cleanVaultPath(answer.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "")
                guard !path.isEmpty, reviewingDraft(in: folder) else { return }
                confirmFolder(path, from: assistant)
            } catch {
                AppLog.write("folder not proposed: \(error.localizedDescription)")
                warningForDraft = "\(assistant) didn't suggest a folder: \(error.localizedDescription)"
            }
        }
    }

    /// The proposed folder, editable before it is used.
    private func confirmFolder(_ path: String, from assistant: String) {
        let alert = NSAlert()
        alert.messageText = "\(assistant) suggests this folder"
        alert.informativeText = "You can change it before using it: missing folders are created when you save."
        let field = NSTextField(string: path)
        field.frame = NSRect(x: 0, y: 0, width: 420, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Use this folder")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let chosen = cleanVaultPath(field.stringValue)
        if !chosen.isEmpty { moveDraft(toFolder: chosen) }
    }

    /// "Cartella delle note…": any folder of Markdown notes (an Obsidian vault, a repository's docs…). Its project
    /// map, if it has one, says where each project's notes go.
    func chooseNotesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.notesFolder
        panel.message = "Choose the notes folder: the notes of your calls go there"
        panel.prompt = "Use this folder"
        NSApp.activate()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        settings.vaultFolder = folder.path
        settingsStore.save(settings)
        refreshTasks()
        AppLog.write("notes folder: \(folder.path)")
    }
}
