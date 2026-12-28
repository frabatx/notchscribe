import EngineCore
import Foundation

extension Processing {
    /// What the assistant is told about where the note could go: the notes folder, the projects of the map with
    /// their folders, the app's own guess, where the notes of the same meeting went, the guessed project's
    /// folders as they are on disk now.
    package struct NoteContext {
        var notes: URL
        var inbox: String
        var attachments: String
        var projects: [ProjectMap.Project]
        var guess: ProjectMap.Project?
        var recent: [String]
        var tree: [String]
        /// The project's sprint folders with the day each started: "`<folder>` (since YYYY-MM-DD)"
        var sprints: [String] = []
        var destination: NoteDestination = .obsidian
        /// The projects of the Notion database (its project property's options), when the notes go there
        var notionProjects: [String] = []
        /// The open tasks of the guessed project: the call may show some of them done or no longer needed
        var openTasks: [BoardTask] = []
        /// The board folder (standardized path) `openTasks` come from: kept with the draft's tasks to close
        var board: String?
        /// The language the note is written in
        var language: NoteLanguage = .english
    }

    /// The call's day ("YYYY-MM-DD"), from the recording's folder ("2026-11-19 09-38-06"); nil for another name.
    static func callDay(of package: MeetingPackage) -> String? {
        let day = String(package.folder.lastPathComponent.prefix(10))
        return day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil ? nil : day
    }

    /// What the assistant is told to choose the folder: the projects of the map, the app's guess (Teams meeting,
    /// people who spoke, words of the transcript), where the same meeting's notes went, the guessed project's folders.
    package static func noteContext(
        for package: MeetingPackage, info: MeetingInfo, settings: Settings, map: ProjectMap,
        folderChoicesURL: URL, notionProjects: [String], board: TaskBoard
    ) -> NoteContext {
        let notes = settings.notesFolder
        let map = settings.notionMap(map, available: notionProjects)
        let meetings = meetingTitles(fromWindowTitles: info.meetingWindowTitles)
        let lines = TranscriptLine.load(from: package)
        let people = Array(Set(lines.map(\.speaker)))
            .filter { $0 != info.recorder && !$0.hasPrefix("Voice ") && !$0.hasPrefix("Voce ")
                && $0.range(of: #"^[MS]\d+$"#, options: .regularExpression) == nil }
        let title = meetings.joined(separator: " · ")
        let text = lines.map(\.text).joined(separator: " ")
        let guess = map.guess(title: title, people: people, text: text)?.project
        // With Notion the remembered "folders" are projects: none is on disk
        let notion = settings.destination == .notion
        let recent = FolderChoices.load(from: folderChoicesURL)
            .folders(for: meetings, in: notion ? nil : notes, day: Processing.callDay(of: package))
            .filter { !notion || notionProjects.contains($0) }
        // Four levels: project, area, sprint, and the sprint's «Call» and «Documenti»
        let tree = notion ? [] : guess?.vaultFolders.first.map { folderTree(in: notes, under: $0, depth: 4, limit: 60) } ?? []
        return Processing.NoteContext(
            notes: notes, inbox: info.obsidianFolder ?? settings.noteInbox, attachments: settings.noteAttachments,
            projects: map.projects, guess: guess, recent: recent, tree: tree,
            sprints: notion ? [] : sprintsWithStart(tree, in: notes), destination: settings.destination,
            notionProjects: notionProjects,
            openTasks: guess.map { tasksACallMayClose(board.load(), project: $0.tag) } ?? [], board: board.folder.standardizedFileURL.path,
            language: settings.notesLanguage)
    }

    /// What the assistant is asked for the note: the same words for Claude and for Codex. It chooses where the note
    /// goes, in Obsidian's style, and offers alternatives the user picks from in the panel. The note is written in
    /// the language of the notes (`context.language`), with its section titles in that language.
    func notePrompt(_ package: MeetingPackage, info: MeetingInfo, context: NoteContext) -> String {
        let root = context.notes.path
        let language = context.language
        let section = language.sections
        let projects = context.projects.compactMap { project in
            project.noteFolder.map { "\(project.name)\(project.tag.isEmpty ? "" : " (tag \(project.tag))") → `\($0)`" }
        }.joined(separator: "; ")
        let guess = context.guess.map { "\($0.name): only a hint (meeting title, people, keywords)" } ?? "none"
        let recent = context.recent.isEmpty ? "none" : context.recent.map { "`\($0)`" }.joined(separator: ", ")
        let tree = context.tree.isEmpty ? "" : "\n- That project's folders, as they are now:\n" + context.tree.map { "  \($0)" }.joined(separator: "\n")
        let day = Processing.callDay(of: package) ?? "the day of the recording"
        let sprints = context.sprints.isEmpty ? "" : " (the sprints and the day they started: \(context.sprints.joined(separator: ", ")))"
        let titles = (info.callWindow.map { "the call's window: \(teamsCallTitle($0)); others: " } ?? "")
            + (info.windowTitles ?? []).filter { $0 != info.callWindow }.joined(separator: " · ")
        let own = (try? String(contentsOf: package.folder.appendingPathComponent("punti.md"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Asked during the call through Claude (notchscribe-engine mcp, add_point)
        let fromAssistant = (try? String(contentsOf: package.assistantPointsURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let written = [own, fromAssistant.isEmpty ? "" : "Asked during the call through Claude:\n\(fromAssistant)"]
            .filter { !$0.isEmpty }.joined(separator: "\n")
        let points = written.isEmpty ? "" : """

            Points \(info.recorder) wants in the note for sure, because they matter to them (files punti.md and punti-da-claude.md):
            \(written)
            Put them forward in a section «\(section.attention)» right after the summary, each developed with what the \
            transcript says; if a point has no match in the call, say so clearly instead of inventing.
            """
        let plain = context.destination.isPlain
        let openTasks = context.openTasks.isEmpty ? "" : """

            Tasks still open on the board for the project \(context.guess?.name ?? "of the call"), from the calls before:
            \(tasksACallMayCloseText(context.openTasks))
            In closes put those this call CLEARLY shows as done, decided otherwise or no longer needed (at most 10), each \
            with the transcript's sentence that proves it: the user chooses which to close. Mentioned does not mean \
            done: if it is still being discussed, put off, started or only promised, it does not go in closes. A task of \
            this list that comes up again still open is not repeated in tasks.
            """
        let sources = """
            The recording is already transcribed: skip the skill's part on transcribing it.
            - Transcript: \(package.folder.path)/transcript.md (the voices M… come from \(info.recorder)'s microphone: \
            the Speaker Mapping says which are theirs and which of others)
            - Screenshots: \(package.folder.path)/frames/
            - Titles of the recorded windows: \(titles.isEmpty ? "none" : titles)
            """
        let closes = context.openTasks.isEmpty ? "" : """
               "closes": [{"id": "<TASK-n of an open task of the list>", "why": "<what the call says, one line>",
                           "quote": "<the transcript's sentence that proves it, short>"}],

            """
        let suggestion = info.example == true ? "" : """
               "projectSuggestion": {"name": "<new project>", "client": "<client or empty string>",
                  "keywords": "<comma-separated keywords>", "folder": "<project root relative to notes, empty for Notion>"},

            """
        let tasks = suggestion + closes + """
               "tasks": [{"title": "<what has to be done, a short sentence starting with the verb>",
                          "person": "<First Last of who does it; several people on the same work: one task, \
            with the names separated by commas>",
                          "project": "<tag of the chosen project, from the map (empty if none)>",
                          "due": "<YYYY-MM-DD only if a deadline was said, otherwise null>",
                          "quote": "<the transcript's sentence it comes from, short>"}]}.
            """
        let whereItGoes: String
        if info.example == true {
            // This prompt is self-contained. The normal note skill asks for earlier calls and project context.
            let target = context.destination == .notion ? "" : "notchscribe example/"
            let image = context.destination == .notion ? "alfa-plan.jpg" : "notchscribe example/alfa-plan.jpg"
            whereItGoes = """
                This is a fictional example for the setup guide. Work only in the current directory.
                Use only transcript.md and frames/frame_000240.jpg. Do not look up people, projects, other notes,
                tasks or past sessions. Do not use any skills or connected services. Write only these two files:
                1. nota-bozza.md: a Markdown meeting note headed by a YAML block with tags: [meeting] and date: \(day).
                Add a # title and embed the slide as ![[alfa-plan.jpg]] on its own line.
                2. nota-bozza.json with the following fields. Keep target and images exactly as shown.
                {"target":"\(target)\(day) - Alfa example.md","why":"Setup example","alternatives":[],
                 "images":[{"from":"frames/frame_000240.jpg","to":"\(image)"}],
                 "decisions":[{"title":"<decision>","status":"taken | postponed | open","detail":"<reason>"}],
                \(tasks)
                Use an empty project tag. The example's tasks stay off the board.
                """
        } else if context.destination == .notion {
            let choices = context.notionProjects
            let context_ = FileManager.default.fileExists(atPath: root) ? """
                - Folder with the notes written before: \(root). Read it for context (previous notes of the same \
                project, people), but do NOT write anything there.

                """ : ""
            whereItGoes = """
                Use the skill \(noteSkillName) to prepare the note of this meeting, recorded with the notchscribe app. \
                The note will go to Notion, as a page of a database: the app saves it when the user approves.
                \(sources)
                \(context_)- Projects of the database (the pages of the Projects database, or the choices of the «Project» column): \(choices.isEmpty ? "none" : choices.joined(separator: ", "))
                - Project according to the app: \(guess)
                - Project of the latest notes of the same meeting: \(recent)
                Choose an existing project. If none fits, leave target without a project. Only include projectSuggestion \
                if the call clearly identifies a new project. It needs the user's approval. \
                The note's name: «YYYY-MM-DD - <short title>» (it becomes the page's title).
                Style of the draft, always: Markdown as in Obsidian, with the YAML properties at the top (tags: [meeting]), \
                the title «# …», links to other notes as [[Note name]] and pictures as ![[<name>.jpg]] (the file's name \
                only), each on a line of its own. The app converts it for Notion when the user saves it: the call's \
                properties become the database's columns, the transcript a page inside the note.
                Write two files in \(package.folder.path):
                1. nota-bozza.md: the whole note, with the useful screenshots embedded as ![[<name>.jpg]];
                2. nota-bozza.json: {"target": "<the project>/<YYYY-MM-DD - short title>.md (without a project: just the .md name)",
                   "why": "<why that project, one line>",
                   "alternatives": [{"folder": "<another suitable project>", "why": "<one line>"}] (0 to 2),
                   "images": [{"from": "frames/<file>.jpg", "to": "<a name that says what it shows>.jpg"}],
                   "decisions": [{"title": "<the decision, one sentence>", "status": "taken | postponed | open",
                                  "detail": "<who agreed and who did not, why, what happens now: one or two sentences>"}],
                \(tasks)
                The decisions are the same as the «\(section.conclusions)», one per row of a Notion database: only the real \
                ones (taken, put off to a date or an event, or left open and to be taken up again), at most 10.
                """
        } else {
            whereItGoes = """
                Use the skill \(noteSkillName) to prepare the \(plain ? "" : "Obsidian ")note of this meeting, recorded with the notchscribe app.
                \(sources)
                - Notes folder (\(plain ? "plain Markdown" : "an Obsidian vault")): \(root). Read it for context (previous notes of the \
                same project, people), but do NOT write anything there: the user will approve the note afterwards.
                - Projects and their folders (from the project map): \(projects.isEmpty ? "none" : projects)
                - Project according to the app: \(guess)
                - Where the latest notes of the same meeting went: \(recent)\(tree)
                You decide where the note goes: the project and, inside its folder, the subfolder holding the material of \
                the same kind (for example a person's calls in «05 - Calls/<person>»). \
                If the project has «NN - Sprint N…» folders, a call's note goes in the «Call» subfolder of the sprint \
                running on the day of the call (\(day)), that is the latest one that already existed that day\(sprints); if \
                that sprint has no «Call», propose it anyway: the app makes it when the user saves. «Documenti» is for the \
                texts written by us (speeches, comparisons, drafts), not for calls. If none fits you may propose a new \
                folder inside the project, named in the style of the ones around it. \
                Use `\(context.inbox)` if no listed project fits. Only include projectSuggestion if the call clearly \
                identifies a new project. Suggest the root without Notes or transcripts. Do not create it or edit the map. \
                Do not put notes in the `\(transcriptionsFolderName)` \
                folders: the app saves the calls' transcripts there by itself. The file's name: «YYYY-MM-DD - <short title>.md».
                Style of the \(plain ? "draft" : "note"), always: Markdown as in Obsidian, with the YAML properties at the top \
                (tags: [meeting], date, project), the title «# …», links to other notes as [[Note name]] and pictures as \
                ![[<name>.jpg]] (the file's name only, no folders).\(plain ? " When the user saves it, the app turns it into plain Markdown with relative links." : "")
                Instead write two files in \(package.folder.path):
                1. nota-bozza.md: the whole note, with the useful screenshots embedded as ![[<name>.jpg]];
                2. nota-bozza.json: {"target": "<your first choice: path relative to the notes folder, with the .md file name>",
                   "why": "<why in that folder, one line>",
                   "alternatives": [{"folder": "<another suitable folder, relative to the notes folder>", "why": "<one line>"}]
                     (0 to 2, only folders that really make sense, existing or new),
                   "images": [{"from": "frames/<file>.jpg", "to": "\(context.attachments)/<project>/<name>.jpg"}],
                \(tasks)
                """
        }
        let prompt = """
            \(whereItGoes)
            The tasks are the concrete tasks taken in the meeting (who does what), \(info.recorder)'s too: at most 12, no \
            vague ideas nor things already done during the call. The user approves them before they go on the board.\(openTasks)
            The action items stay in the note too. In «\(language.referencesHeading)» use the paths of this folder.
            Write the note, the tasks, the decisions and every reason in \(language.name), with the sections titled as \
            here: «\(section.summary)», «\(section.attention)», «\(section.positions)», «\(section.conclusions)», \
            «\(section.marked)», «\(section.actions)», «\(language.referencesHeading)».
            Under the summary (and under the «\(section.attention)», if \
            any) always put these two sections.
            - «\(section.positions)»: for each person who had a role in the discussion, what they argued, proposed, \
            objected or asked, and whether they changed their mind along the way; with a short sentence of the \
            transcript in quotes when it conveys the idea. Where two people disagreed say so clearly and explain both views.
            - «\(section.conclusions)»: for each topic discussed, where it ended up (decided, put off, left open), who \
            agreed and who did not, and what happens now. Keep decisions taken well apart from ideas only floated.
            The length follows the call: a long meeting is not summed up in a page. Every topic discussed for more than \
            a few minutes has its own paragraph, with the reasoning and the concrete examples that came up (numbers, \
            documents, cases, dates), not only the conclusion.
            Marked moments ⭐ (a section of the transcript, if there is one): the points \(info.recorder) wanted to fix \
            during the call. For each one read the transcript a couple of minutes before and after, and in the note make a \
            section «\(section.marked)» with: what was being said, why it matters (taking their note into account, if \
            any), what follows from it.\(points)
            At the end answer with a single line: OK.
            """
        return prompt
    }
}
