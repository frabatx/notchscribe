import ApplicationCore
import EngineCore
import SwiftUI

/// The panel under the menu bar icon.
struct PanelView: View {
    @ObservedObject var model: AppModel
    /// The "⋯" button: the menu with everything else (folders, settings, quit)
    var onMenu: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let prompt = model.prompt { promptBanner(prompt) }
            if model.phase == .idle, model.jobs.next == nil, model.drafts.isEmpty,
               !model.showingNotices, !model.teamsCallActive {
                if let sparkle = model.sparkle {
                    if let version = sparkle.version {
                        HStack {
                            Label("notchscribe \(version) available", systemImage: "arrow.down.circle")
                            Spacer()
                            Button(sparkle.installPending ? "Update Details…" : "View Update…") {
                                if sparkle.installPending { SettingsWindow.show(model: model) }
                                else { sparkle.check() }
                            }
                        }.font(.callout)
                    }
                } else {
                    UpdateBanner(updates: model.updates) { SettingsWindow.show(model: model) }
                }
            }
            if model.settings.showsCallCard, let card = model.callCard, model.phase == .idle || model.isRecording {
                CallCardView(model: model, card: card)
            }
            if model.phase == .idle || model.isRecording, model.jobs.next != nil || !model.drafts.isEmpty {
                afterRecordings
            }
            if model.showingNotices { NoticesView(model: model) } else { content }
            Divider()
            footer
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 500, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle:
            VStack(alignment: .leading, spacing: 10) {
                Picker("", selection: $model.panelTab) {
                    Text("Record").tag(AppModel.PanelTab.record)
                    Text("Today").tag(AppModel.PanelTab.today)
                    Text("People & voices").tag(AppModel.PanelTab.people)
                }
                .pickerStyle(.segmented).labelsHidden()
                switch model.panelTab {
                case .record: idle
                case .today: TodayView(model: model)
                case .people: PeopleView(model: model)
                }
            }
        case .recording(let started): recording(since: started)
        case .processing(let step): processing(step)
        case .review(let draft, let folder): review(draft, folder: folder)
        case .done(let note, let folder): done(note: note, folder: folder)
        case .failed(let message, let folder): failed(message, folder: folder)
        }
    }

    // MARK: - Before recording

    private var idle: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Preset", selection: Binding(
                get: { model.selectedPreset.id },
                set: { id in if let preset = model.settings.presets.first(where: { $0.id == id }) { model.select(preset: preset) } }
            )) {
                ForEach(model.settings.presets) { Text($0.name).tag($0.id) }
            }
            MediaView(model: model, media: model.media)
            Picker("Live captions", selection: Binding(
                get: { model.settings.captionLocale }, set: { model.select(captionLocale: $0) }
            )) {
                Text("Italian").tag("it_IT")
                Text("English").tag("en_US")
                Text("Off").tag("off")
            }
            Toggle(isOn: Binding(
                get: { model.selectedPreset.recognizeVoices == true },
                set: { model.setVoiceRecognition($0, for: model.selectedPreset.id) }
            )) {
                Text("Recognize voices with the library (only on this Mac)")
            }
            .help("Names the voices the screen leaves anonymous, and learns the ones with a sure name. "
                + "Voiceprints are biometric data: turn this on only where it's allowed.")
            Text(presetSummary(model.selectedPreset))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button { model.toggleRecording() } label: { Label("Record", systemImage: "record.circle.fill") }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .keyboardShortcut(.defaultAction)
                Text("⌃⌥R").font(.caption).foregroundStyle(.tertiary)
                Spacer()
                if model.teamsCallActive {
                    Label("Teams call in progress", systemImage: "phone.fill").font(.caption).foregroundStyle(.green)
                }
            }
        }
        .onAppear {
            model.refreshMicrophones()
            Task { await model.refreshSources() }
        }
    }

    // MARK: - Recording

    private func recording(since started: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(.red).frame(width: 10, height: 10)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(clock(context.date.timeIntervalSince(started))).font(.title3.monospacedDigit().bold())
                }
                Spacer()
                Text(model.selectedSource?.label ?? model.recordingPreset.source.label)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            MediaView(model: model, media: model.media)
            if model.microphoneOff {
                Label("Microphone muted: what you say (and anyone near you) isn't saved", systemImage: "mic.slash.fill")
                    .font(.callout).foregroundStyle(.orange).lineLimit(2)
            }
            if model.settings.captionLocale != "off" { liveCaptions }
            HStack(spacing: 6) {
                Button { model.mark(note: model.markNote) } label: { Label("Mark moment", systemImage: "star.fill") }
                    .help("A bookmark here: Claude rereads this part of the call carefully (⌃⌥M)")
                TextField("with a note, if you like…", text: $model.markNote)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.mark(note: model.markNote) }
                Text(model.markers > 0 ? "\(model.markers) ⭐" : "⌃⌥M").font(.caption).foregroundStyle(.tertiary)
            }
            pointsField
            if model.confirmingDiscard {
                discardQuestion
            } else {
                HStack {
                    Spacer()
                    Button { model.toggleMicrophone() } label: {
                        Label(model.microphoneOff ? "Unmute" : "Mute microphone",
                              systemImage: model.microphoneOff ? "mic.fill" : "mic.slash.fill")
                    }
                    .help("What you say while muted isn't saved (⌃⌥S). People in the call still hear you.")
                    Toggle(isOn: $model.keepOpen) { Image(systemName: "pin.fill") }
                        .toggleStyle(.button).help("Keep the panel open to follow the live captions")
                    Button { model.askDiscard() } label: { Label("Discard", systemImage: "trash") }
                        .help("You don't need this call: the recording stops and goes to the Trash, with no transcript or note")
                    Button { model.toggleRecording() } label: { Label("Stop", systemImage: "stop.fill") }
                        .help("End of the call: the transcript and the note come next (⌃⌥R)")
                }
            }
        }
    }

    /// After "Discard": one more click, so a slip of the mouse does not throw a call away.
    private var discardQuestion: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash.fill").foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 1) {
                Text("Discard this recording?").bold()
                Text("It stops and goes to the Trash, where you can still recover it. No transcript, no note.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Keep recording") { model.confirmingDiscard = false }
            Button("Discard") { Task { await model.discard() } }
                .buttonStyle(.borderedProminent).tint(.red)
        }
        .font(.callout)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.08)))
    }

    private var liveCaptions: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.captions.lines.isEmpty {
                Text("Live captions show up here as people speak…").foregroundStyle(.tertiary)
            }
            ForEach(model.captions.lines.suffix(4)) { line in
                let speaker = Text(line.shownAs).bold().foregroundColor(line.speaker == "Tu" ? .green : .blue)
                let words = Text(line.text).foregroundColor(line.isFinal ? .primary : .secondary)
                Text("\(speaker)  \(words)")
                    .lineLimit(2)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, minHeight: 92, maxHeight: 92, alignment: .bottomLeading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    // MARK: - After recording

    /// What the recorder wants in the note for sure: Claude puts it in evidence ("Points of attention").
    private var pointsField: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Once written, the placeholder is gone: the caption says what the field is for
            if !model.notePoints.text.isEmpty {
                Label("Points the note must include", systemImage: "pin")
                    .font(.caption).foregroundStyle(.secondary)
            }
            TextField("Points the note must include: what matters to you…", text: $model.notePoints.text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .help("Write them during or after the call: Claude highlights them in the note, checking them against the transcript")
        }
    }

    private func processing(_ step: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(step).font(.callout).lineLimit(2)
        }
            // Still in time: the points go to Claude with the draft
            if model.isRecording == false { pointsField }
        }
    }

    /// What happens after the recordings, in the background: transcripts and notes in the works, and the notes
    /// waiting to be looked at. Shown before and during a recording: none of it blocks the next one.
    private var afterRecordings: some View {
        VStack(alignment: .leading, spacing: 5) {
            // The ones that failed are in Notifications, with their "Try again"
            ForEach(model.jobs.pending) { job in
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("\(job.title) · \(job.step)\(job.note ? "" : " · no note")").lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    if job.note {
                        Button("No note") { model.skipNote(job.folder) }
                            .buttonStyle(.borderless).font(.caption)
                            .help(job.kind == .draft
                                ? "You don't need a note for this call: stops the one writing it. The transcript stays."
                                : "You don't need a note for this call: once the transcript is done, no note is written.")
                    }
                }
            }
            ForEach(model.drafts.prefix(4)) { pending in
                HStack(spacing: 8) {
                    Image(systemName: "doc.text.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(pending.title).lineLimit(1)
                        Text("Note to review · recorded on \(RecordingJob.title(of: pending.folder))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Review") { model.openDraft(pending.folder) }
                        .disabled(model.isBusy)
                        .help(model.isBusy ? "After the recording" : "Open the draft to save or discard it")
                }
            }
            if model.drafts.count > 4 {
                Text("and \(model.drafts.count - 4) more notes to review").font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    private func review(_ draft: NoteDraft, folder: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(model.settings.destination == .obsidian ? "Note draft: save it to Obsidian?" : "Note draft: save it?",
                  systemImage: "doc.text.magnifyingglass").font(.headline)
            whereItGoes(draft)
            Text(destinationText(draft)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                .help(draft.noteURL(notes: model.settings.notesFolder).path)
            ScrollView {
                markdownPreview(draft.markdown).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 260)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            HStack {
                Button { model.saveDraft() } label: { Label(model.settings.destination.saveTitle, systemImage: "square.and.arrow.down") }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.savingNote)
                if model.savingNote {
                    ProgressView().controlSize(.small)
                    Text("Writing to Notion…").font(.caption).foregroundStyle(.secondary)
                }
                Button("Discard") { model.discardDraft() }.disabled(model.savingNote)
                Spacer()
                Button("Open draft") { model.open(draft.draftURL) }
                Button("Folder") { model.reveal(folder) }
            }
            if !draft.images.isEmpty {
                let screenshots = draft.images.count == 1 ? "1 screenshot" : "\(draft.images.count) screenshots"
                Text(model.settings.destination == .notion
                    ? "It will also upload \(screenshots) to Notion"
                    : "It will also copy \(screenshots) to the images folder")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            if model.isExample(folder) {
                Label("This is the guide's example: its tasks don't go on the board.", systemImage: "graduationcap")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                if !draft.tasks.isEmpty { proposedTasks(draft.tasks) }
                // Only the ones still open on the board, and only on the board they were proposed for
                let closes = draft.closes(onBoard: model.boardCheckFolder).compactMap { close in
                    model.tasks.first { $0.id == close.id && !$0.isDone }.map { (close, $0) }
                }
                if !closes.isEmpty { proposedCloses(closes) }
            }
            if model.settings.destination == .notion, !draft.decisions.isEmpty { decisions(draft.decisions) }
            HStack(alignment: .top, spacing: 6) {
                pointsField
                Button("Redo the draft") { model.redraft() }
                    .help("The note is written again with these points, in the background: a notification tells you when it's ready")
            }
            if !model.voiceGroupsHere.isEmpty { unnamedVoices }
        }
    }

    /// "Goes in": the assistant's choice and alternatives first, then the project's folders as they are on disk,
    /// the other projects, a folder written by hand, or one the assistant proposes on request.
    @ViewBuilder private func whereItGoes(_ draft: NoteDraft) -> some View {
        if model.settings.destination == .notion { notionProject(draft) } else { folderChoice(draft) }
    }

    /// With Notion: the project the note goes under (the database's project property), the assistant's choice first.
    private func notionProject(_ draft: NoteDraft) -> some View {
        let assistant = model.services.processing.assistant(for: model.settings.assistant).name
        let name = { (project: String) in project.isEmpty ? "No project" : project }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("Project").foregroundStyle(.secondary)
                Menu {
                    Section("\(assistant)'s suggestions") {
                        Button("✓ \(name(draft.folder))") {}.help(draft.why ?? "")
                        ForEach(draft.alternatives, id: \.self) { alternative in
                            Button(name(alternative.folder)) { model.moveDraft(toFolder: alternative.folder) }
                                .help(alternative.why ?? "")
                        }
                    }
                    Section("Projects in the database") {
                        ForEach(model.draftFolders, id: \.self) { project in
                            Button((project == draft.folder ? "✓ " : "") + project) { model.moveDraft(toFolder: project) }
                        }
                        Button("No project") { model.moveDraft(toFolder: "") }
                    }
                } label: {
                    Label(name(draft.folder), systemImage: "tag")
                }
                .help("The project goes in the page's project property")
            }
            if let why = draft.why, !why.isEmpty {
                Text(why).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if let warning = model.warningForDraft {
                Button { model.warningForDraft = nil } label: {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func folderChoice(_ draft: NoteDraft) -> some View {
        let assistant = model.services.processing.assistant(for: model.settings.assistant).name
        let base = model.draftProjectFolder
        let inProject = { (folder: String) -> String in
            folder == base ? "(project folder)" : base.isEmpty ? folder : String(folder.dropFirst(base.count + 1))
        }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("Goes in").foregroundStyle(.secondary)
                Menu {
                    Section("\(assistant)'s suggestions") {
                        Button("✓ \(draft.folder)") {}.help(draft.why ?? "")
                        ForEach(draft.alternatives, id: \.self) { alternative in
                            Button(alternative.folder) { model.moveDraft(toFolder: alternative.folder) }
                                .help(alternative.why ?? "")
                        }
                    }
                    Section(base.isEmpty ? "Folders" : "Folders in \((base as NSString).lastPathComponent)") {
                        ForEach(model.draftFolders, id: \.self) { folder in
                            Button((folder == draft.folder ? "✓ " : "") + inProject(folder)) { model.moveDraft(toFolder: folder) }
                        }
                    }
                    Menu("Other projects") {
                        ForEach(model.projects, id: \.name) { project in
                            if let folder = project.vaultFolders.first {
                                Button(project.name) { model.moveDraft(toFolder: folder) }
                            }
                        }
                        Button("Inbox (\(model.settings.noteInbox))") { model.moveDraft(toFolder: model.settings.noteInbox) }
                    }
                    Divider()
                    Button("New folder…") { model.newFolderForDraft() }
                    Button("Ask \(assistant) for a new folder…") { model.askFolderForDraft() }
                } label: {
                    Label(inProject(draft.folder), systemImage: "folder")
                }
                .help("The folders update by themselves: one you make by hand shows up at once. New ones are created when you save.")
                if model.askingFolder {
                    ProgressView().controlSize(.small)
                    Text("\(assistant) is looking for a folder…").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let why = draft.why, !why.isEmpty {
                Text(why).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if model.draftFolderIsNew {
                Label("New folder: it will be created when you save", systemImage: "folder.badge.plus")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let warning = model.warningForDraft {
                Button { model.warningForDraft = nil } label: {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// The note's path in the notes folder, or in full (with ~) when the project keeps its notes elsewhere.
    private func destinationText(_ draft: NoteDraft) -> String {
        if model.settings.destination == .notion {
            return "Notion › \(model.settings.notionDataSourceName ?? "database to choose") › \(draft.fileName.replacingOccurrences(of: ".md", with: ""))"
        }
        guard let root = draft.root, root.standardizedFileURL != model.settings.notesFolder.standardizedFileURL else {
            return draft.target
        }
        return (draft.noteURL(notes: model.settings.notesFolder).path as NSString).abbreviatingWithTildeInPath
    }

    private func done(note: URL?, folder: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(note == nil ? "Transcript ready" : model.settings.destination.savedTitle, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            if let note {
                Text(note.isFileURL ? note.lastPathComponent : "Notion › \(model.settings.notionDataSourceName ?? "database")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if note != nil, model.tasksFromCall > 0 || model.tasksClosedByCall > 0 {
                HStack {
                    Label([model.tasksFromCall > 0 ? "\(model.tasksFromCall) \(model.tasksFromCall == 1 ? "task" : "tasks") on the board" : nil,
                           model.tasksClosedByCall > 0 ? "\(model.tasksClosedByCall) closed" : nil]
                        .compactMap { $0 }.joined(separator: ", "), systemImage: "checklist").font(.callout)
                    Button("Open the board") { model.openBoard() }.buttonStyle(.link)
                }
            }
            if note == nil { transcriptPreview }
            if note == nil, !model.transcript.isEmpty { pointsField }
            if !model.voiceGroupsHere.isEmpty { unnamedVoices }
            HStack {
                if let note { Button(model.settings.destination.openTitle) { model.openNote(note) } }
                if note == nil, !model.transcript.isEmpty {
                    Button("Prepare the note") { model.prepareNote(folder) }
                        .disabled(model.jobs.pending.contains { MeetingPackage.sameFolder($0.folder, folder) })
                }
                Button("Open folder") { model.reveal(folder) }
                Spacer()
                Button("Close") { model.dismiss() }
            }
        }
    }

    private var transcriptPreview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if model.transcript.isEmpty { Text("No speech recognized").foregroundStyle(.tertiary) }
                ForEach(model.transcript) { line in
                    let time = Text("[\(line.time)]").foregroundColor(.secondary)
                    Text("\(Text(line.speaker).bold()) \(time)  \(line.text)")
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 170)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    private func failed(_ message: String, folder: URL?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).lineLimit(4)
            HStack {
                if message == AppModel.permissionMessage {
                    Button("Open System Settings") { model.openScreenRecordingSettings() }
                }
                if let folder {
                    Button("Try again") { model.enqueue(folder, .transcribe) }
                    Button("Open folder") { model.reveal(folder) }
                }
                Spacer()
                Button("Close") { model.dismiss() }
            }
        }
    }

    // MARK: - Pieces

    /// The tasks Claude found in the call: the ticked ones go on the board with "Save to Obsidian".
    /// The decisions of the call that become rows of the Notion database, with their state.
    private func decisions(_ decisions: [NoteDraft.CallDecision]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Decisions: they go in the decisions database when you save").font(.caption).foregroundStyle(.secondary)
            ForEach(decisions, id: \.self) { decision in
                HStack(spacing: 6) {
                    let state = decision.status.lowercased()
                    // "taken", "postponed", "open" (the Italian "presa", "rimandata", "aperta" of the drafts written before)
                    let taken = ["taken", "presa"].contains(state), postponed = ["postponed", "rimandata"].contains(state)
                    Circle().fill(taken ? Color.green : postponed ? .yellow : .orange)
                        .frame(width: 7, height: 7)
                    Text(decision.title).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(taken ? "Taken" : postponed ? "Postponed" : "Open").foregroundStyle(.secondary)
                }
                .font(.callout)
                .help(decision.detail ?? "")
            }
        }
    }

    private func proposedTasks(_ tasks: [NoteDraft.ProposedTask]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tasks from the call: the ticked ones go on the board when you save")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
            VStack(alignment: .leading, spacing: 4) {
            ForEach(tasks) { task in
                Button { model.toggleProposedTask(task.id) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: task.keep ? "checkmark.square.fill" : "square")
                            .foregroundStyle(task.keep ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        Text(task.title).lineLimit(1)
                        Spacer(minLength: 4)
                        // First names, without mine when I am alone
                        let others = task.people.count == 1 && sameName(task.people[0], model.settings.recorderName) ? [] : task.people
                        if !others.isEmpty {
                            Text(others.map { $0.split(separator: " ").first.map(String.init) ?? $0 }.joined(separator: ", "))
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        if let project = task.project, !project.isEmpty {
                            Text(model.projectName(project)).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        if let due = task.due { DueLabel(due: due, today: model.today) }
                    }
                    .font(.callout)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(task.quote.map { "“\($0)”" } ?? "")
            }
            }
            }
            // Room for six; more scroll, so the panel stays on the screen
            .frame(height: min(CGFloat(tasks.count) * 22, 132))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    /// Open tasks of the board the call shows done or no longer needed: the user ticks the ones to close.
    private func proposedCloses(_ closes: [(NoteDraft.ProposedClose, BoardTask)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tasks the call shows as done or no longer needed: tick the ones to close when you save")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
            VStack(alignment: .leading, spacing: 6) {
            ForEach(closes, id: \.0.id) { close, task in
                Button { model.toggleProposedClose(close.id) } label: {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: close.close ? "checkmark.square.fill" : "square")
                            .foregroundStyle(close.close ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(task.title).lineLimit(1)
                            if let why = close.why, !why.isEmpty {
                                Text(why).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 4)
                        Text(task.id).font(.caption).foregroundStyle(.tertiary)
                    }
                    .font(.callout)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(close.quote.map { "“\($0)”" } ?? "")
            }
            }
            }
            // Room for four; more scroll, so the panel stays on the screen
            .frame(height: min(CGFloat(closes.count) * 40, 160))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    /// The voices the engine could not name, the alike ones together: telling who they were teaches the library.
    private var unnamedVoices: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Unnamed voices: tell me who they are and next time I'll recognize them. The ones that sound alike are together")
                .font(.caption).foregroundStyle(.secondary)
            let groups = model.voiceGroupsHere
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(groups) { VoiceGroupRow(model: model, group: $0, here: model.shownFolder) }
                }
            }
            // Room for four; more scroll, so the panel stays on the screen
            .frame(height: min(CGFloat(groups.count) * 60, 240))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    private func promptBanner(_ text: String) -> some View {
        HStack {
            if let stopAt = model.autoStopAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, Int(stopAt.timeIntervalSince(context.date).rounded(.up)))
                    Label("\(text) in \(left) s", systemImage: "phone.down.fill").font(.callout)
                }
            } else {
                Label(text, systemImage: "phone.fill").font(.callout)
            }
            Spacer()
            if model.isRecording {
                Button(model.autoStopAt == nil ? "Stop" : "Stop now") { model.toggleRecording() }
                Button("Discard") { model.askDiscard() }
                    .help("You don't need this call: no transcript or note, the recording goes to the Trash")
                Button("Keep recording") { model.keepRecording() }
            } else if !model.isBusy {
                Button("Record") { model.recordOfferedCall() }
                Button("No") { model.prompt = nil }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08)))
    }

    private var footer: some View {
        HStack {
            Text(model.settings.recorderName).font(.caption2).foregroundStyle(.tertiary)
            Spacer()
            noticesButton
            Button("Settings…") { SettingsWindow.show(model: model) }.buttonStyle(.link)
            Button(action: onMenu) { Image(systemName: "ellipsis.circle") }
                .buttonStyle(.borderless).help("More: recordings, reprocess, quit")
        }
        .font(.caption)
    }

    /// The bell: opens and closes Notifications; a red dot and the number when something new is there.
    private var noticesButton: some View {
        let unread = model.unreadNotices
        return Button { model.showingNotices.toggle() } label: {
            HStack(spacing: 3) {
                Image(systemName: model.showingNotices ? "bell.fill" : "bell")
                    .overlay(alignment: .topTrailing) {
                        if unread > 0 { Circle().fill(.red).frame(width: 6, height: 6).offset(x: 2, y: -1) }
                    }
                if unread > 0 { Text("\(unread)").monospacedDigit() }
            }
        }
        .buttonStyle(.borderless)
        .help(unread > 0 ? "Notifications: \(unread) new" : "Notifications")
    }

    /// A light Markdown view: headings in bold, list items and paragraphs as they are, inline styles rendered.
    private func markdownPreview(_ markdown: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(markdown.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, raw in
                let line = String(raw)
                if line.hasPrefix("#") {
                    Text(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
                        .font(line.hasPrefix("# ") ? .title3.bold() : .headline)
                        .padding(.top, 4)
                } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    Spacer().frame(height: 2)
                } else {
                    Text((try? AttributedString(markdown: line)) ?? AttributedString(line)).font(.callout)
                }
            }
        }
    }

    private func presetSummary(_ preset: Preset) -> String {
        [
            preset.headphones ? "with headphones" : "without headphones (echo removed)",
            preset.writeNote ? "note draft to approve" : "transcript only",
            preset.obsidianFolder.map { "folder \($0)" } ?? "folder chosen by Claude",
        ].joined(separator: " · ")
    }
}

func clock(_ seconds: TimeInterval) -> String {
    let total = Int(max(seconds, 0))
    return total >= 3600
        ? String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
        : String(format: "%02d:%02d", total / 60, total % 60)
}

/// Before and during a call: which meeting and project it is, who the call showed speaking, the notes to look at.
struct CallCardView: View {
    @ObservedObject var model: AppModel
    let card: CallCard

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill").foregroundStyle(.secondary)
                Text(card.project?.name ?? "Project not recognized").bold()
                if let client = card.project?.client, !client.isEmpty {
                    Text(client).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .font(.callout)
            if let meeting = card.meeting {
                Text("“\(meeting)”").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if !card.people.isEmpty {
                Text("With " + card.people.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            briefing
            if !card.tasks.isEmpty {
                Text("Open tasks (\(card.tasks.count))").font(.caption2).foregroundStyle(.tertiary).padding(.top, 2)
                ForEach(card.tasks.prefix(3)) { task in
                    HStack(spacing: 6) {
                        Text(task.title).lineLimit(1)
                        Spacer(minLength: 4)
                        if let who = task.assignees.first, !sameName(who, model.settings.recorderName) {
                            Text(who.split(separator: " ").first.map(String.init) ?? who).foregroundStyle(.secondary)
                        }
                        if let due = task.due { DueLabel(due: due, today: model.today, done: task.isDone) }
                    }
                    .font(.caption)
                }
            }
            if !card.notes.isEmpty {
                Text("Worth a look").font(.caption2).foregroundStyle(.tertiary).padding(.top, 2)
                ForEach(card.notes) { note in
                    Button { model.openVaultNote(note.path) } label: {
                        HStack(spacing: 6) {
                            Text(shortDay(note.date) ?? note.date).monospacedDigit().foregroundStyle(.secondary)
                            Text(note.title).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(note.reason).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        .font(.caption)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(model.settings.destination.openTitle)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }
    /// Claude's lines when ready; until then (or without Claude) the key parts of the last note.
    @ViewBuilder private var briefing: some View {
        if let briefing = card.briefing {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("To be up to speed").font(.caption2).foregroundStyle(.tertiary)
                    Spacer()
                    Button { model.remakeBriefing() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).font(.caption2).help("Redo the briefing with the notes as they are now")
                }
                ForEach(briefing.lines) { line in
                    Text("\(Text(line.kind.rawValue).foregroundColor(.secondary)) \(line.text)")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 2)
        } else {
            if let highlights = card.highlights {
                VStack(alignment: .leading, spacing: 2) {
                    if let summary = highlights.summary {
                        Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    }
                    ForEach(Array((highlights.decisions.prefix(2) + highlights.actions.prefix(2)).enumerated()), id: \.offset) { _, line in
                        Text("• " + line).font(.caption).lineLimit(1)
                    }
                }
                .padding(.top, 2)
            }
            switch card.briefingState {
            case .working:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Claude is preparing the briefing…").font(.caption2).foregroundStyle(.tertiary)
                }
            case .failed(let message):
                HStack(spacing: 6) {
                    Text("Briefing failed: \(message)").font(.caption2).foregroundStyle(.orange).lineLimit(1)
                    Button("Try again") { model.remakeBriefing() }.buttonStyle(.link).font(.caption2)
                }
            case .none:
                EmptyView()
            }
        }
    }
}

