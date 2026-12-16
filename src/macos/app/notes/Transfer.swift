import AppKit
import ApplicationCore
import EngineCore
import EngineMac
import Foundation

/// "Bring in your existing calls": the calls of another place (a vault, a folder, Notion) copied where the notes go now,
/// in the background, with the count first. Nothing is touched where they come from; the ones brought another time
/// are skipped, so it can be stopped and taken up again.
struct TransferState: Equatable {
    enum Phase: Equatable {
        case idle
        case counting
        /// Counted: how many there are, how many brought already
        case counted
        case running
        case finished
        case stopped
        case failed(String)
    }

    var phase = Phase.idle
    var progress = TransferProgress()
    /// "Obsidian vault ~/Notes → Notion"
    var route = ""
}

extension AppModel {
    /// Where the notes go now, as a place to bring calls to
    var transferDestination: TransferPlace? {
        switch settings.destination {
        case .notion: settings.notionDataSource.map(TransferPlace.notion)
        case .obsidian: .folder(settings.notesFolder, plain: false)
        case .folder: .folder(settings.notesFolder, plain: true)
        }
    }

    func transferSource(_ kind: NoteDestination, folder: String) -> TransferPlace? {
        switch kind {
        case .notion: settings.notionDataSource.map(TransferPlace.notion)
        case .obsidian: folder.isEmpty ? nil : .folder(URL(fileURLWithPath: folder), plain: false)
        case .folder: folder.isEmpty ? nil : .folder(URL(fileURLWithPath: folder), plain: true)
        }
    }

    /// Counts (`dryRun`) or brings the calls from `kind` (a folder's path, for the folders) to where the notes go.
    func runTransfer(from kind: NoteDestination, folder: String, dryRun: Bool) {
        guard transferTask == nil else { return }
        guard let source = transferSource(kind, folder: folder), let destination = transferDestination else {
            transfer.phase = .failed("Choose where to bring them from and where the notes go")
            return
        }
        guard source != destination else {
            transfer.phase = .failed("That is the same place the notes already go to")
            return
        }
        let needsNotion = kind == .notion || settings.destination == .notion
        let client = services.notionClient
        if needsNotion && client == nil {
            transfer.phase = .failed("Notion is not connected: connect it above")
            return
        }
        var map = ProjectMap(projects: [])
        for case .folder(let url, _) in [source, destination] {
            if let found = ProjectMap.load(vault: url) { map = found; break }
        }
        let (attachments, inbox, recorder) = (settings.noteAttachments, settings.noteInbox, settings.recorderName)
        let language = settings.notesLanguage
        // Where the notes of each meeting were saved: a call from Notion goes where the others of its meeting are
        let folders = FolderChoices.load(from: settingsStore.folderChoicesURL)
        transfer = TransferState(phase: dryRun ? .counting : .running, route: "\(source.name) → \(destination.name)")
        AppLog.write("\(dryRun ? "counting" : "bringing in") the calls: \(transfer.route)")
        transferTask = Task { [weak self] in
            do {
                let result = try await transferCalls(
                    from: source, to: destination, client: client, map: map, attachments: attachments, inbox: inbox,
                    recorder: recorder, dryRun: dryRun, folders: folders, language: language
                ) { state in
                    await MainActor.run { self?.transfer.progress = state }
                }
                self?.transfer.progress = result
                self?.transfer.phase = dryRun ? .counted : .finished
                if !dryRun {
                    AppLog.write("calls brought in: \(result.done), brought in before \(result.skipped), problems \(result.failed.count)")
                    for failure in result.failed { AppLog.write("  call not brought in: \(failure)") }
                }
            } catch is CancellationError {
                self?.transfer.phase = .stopped
                AppLog.write("call transfer stopped")
            } catch {
                self?.transfer.phase = .failed(error.localizedDescription)
                AppLog.write("call transfer failed: \(error.localizedDescription)")
            }
            self?.transferTask = nil
        }
    }

    func stopTransfer() {
        transferTask?.cancel()
    }
}

import SwiftUI

/// In Settings › Notes: the calls you have elsewhere, brought here.
struct TransferSection: View {
    @ObservedObject var model: AppModel
    @State private var kind = NoteDestination.obsidian
    @State private var folder = ""

    private var state: TransferState { model.transfer }
    private var busy: Bool { state.phase == .counting || state.phase == .running }

    var body: some View {
        Section("Bring in your existing calls") {
            Picker("From", selection: $kind) {
                ForEach(NoteDestination.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .disabled(busy)
            if kind != .notion {
                FolderRow(title: kind == .obsidian ? "Vault" : "Folder", path: folder.isEmpty ? "not chosen yet" : folder) {
                    if let path = chooseFolder(starting: folder.isEmpty ? model.settings.vaultFolder : folder,
                                               message: "Choose where to bring the calls from") {
                        folder = path
                    }
                }
                .disabled(busy)
            }
            LabeledContent("To") { Text(model.transferDestination?.name ?? "choose above where the notes go").foregroundStyle(.secondary) }
            HStack(spacing: 8) {
                Button("Count") { model.runTransfer(from: kind, folder: folder, dryRun: true) }.disabled(busy)
                Button("Bring in") { model.runTransfer(from: kind, folder: folder, dryRun: false) }.disabled(busy)
                if busy {
                    ProgressView().controlSize(.small)
                    Button("Stop") { model.stopTransfer() }
                }
                Spacer()
            }
            if state.phase != .idle { status }
            Note("It is always a copy: nothing changes where they are now. Note, transcript and pictures go together; with "
                + "Notion, projects and people get linked by themselves. The ones already brought in are skipped, so you "
                + "can stop and pick up again later. With Notion it takes a few seconds per call.")
        }
        .onAppear(perform: defaults)
    }

    @ViewBuilder private var status: some View {
        let progress = state.progress
        let pending = max(progress.total - progress.skipped, 0)
        switch state.phase {
        case .counting:
            Text("Counting…").foregroundStyle(.secondary)
        case .counted:
            Text("\(calls(progress.total)) found: \(progress.skipped) already brought in, \(pending) to bring in.")
        case .running:
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(progress.done), total: Double(max(pending, 1)))
                Text("\(progress.done) of \(pending)" + (progress.current.map { " · \($0)" } ?? ""))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
        case .finished, .stopped:
            Text((state.phase == .stopped ? "Stopped: " : "Done: ") + "\(calls(progress.done)) brought in"
                + (progress.skipped > 0 ? ", \(progress.skipped) already there" : "") + ".")
        case .failed(let why):
            Text(why).foregroundStyle(.red)
        case .idle:
            EmptyView()
        }
        if !progress.failed.isEmpty {
            Text("With problems (\(progress.failed.count)): " + progress.failed.prefix(3).joined(separator: "; "))
                .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func calls(_ count: Int) -> String { count == 1 ? "1 call" : "\(count) calls" }

    /// From where the notes do not go now: the Obsidian vault when they go to Notion or a folder, Notion otherwise
    private func defaults() {
        guard folder.isEmpty else { return }
        switch model.settings.destination {
        case .notion:
            kind = .obsidian
            folder = ObsidianVault.all().first?.path ?? model.settings.vaultFolder
        case .obsidian:
            kind = model.settings.notionDataSource != nil ? .notion : .folder
        case .folder:
            kind = .obsidian
            folder = ObsidianVault.all().first { $0.path != model.settings.vaultFolder }?.path ?? ""
        }
    }
}
