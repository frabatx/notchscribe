import ApplicationCore
import EngineCore
import EngineMac
import Foundation

/// Which call this is and what to look at before talking: from the Teams meeting's title, the people the call
/// shows as speaking and the project map in the vault.
struct CallCard: Equatable {
    var meeting: String?
    var project: ProjectMap.Project?
    var people: [String]
    var notes: [RelatedNote]
    /// The key parts of the most relevant note, shown while Claude writes the briefing (or without it)
    var highlights: NoteHighlights?
    /// Open tasks of the project or of the people in the call
    var tasks: [BoardTask] = []
    /// Claude's few lines to be on top of the call
    var briefing: Briefing?
    var briefingState = BriefingState.none

    enum BriefingState: Equatable { case none, working, failed(String) }

    static func highlights(for notes: [RelatedNote], in vault: URL) -> [(note: RelatedNote, highlights: NoteHighlights)] {
        notes.map { note in
            let text = try? String(contentsOf: vault.appendingPathComponent(note.path), encoding: .utf8)
            return (note, noteHighlights(text ?? ""))
        }
    }
}

@MainActor
final class CallCardActivity {
    fileprivate var peopleOnScreen: [String] = []
    fileprivate var source: [String]?
    fileprivate var briefings: [String: Briefing] = [:]
    fileprivate var briefingsWorking = Set<String>()
}

extension AppModel {
    func resetCallPeople() {
        cardActivity.peopleOnScreen = []
    }

    func sawOnScreen(_ name: String) {
        guard !cardActivity.peopleOnScreen.contains(where: { samePerson($0, name) }), name != settings.recorderName else { return }
        cardActivity.peopleOnScreen.append(name)
    }

    /// Makes the call card again when the Teams meeting or the people on screen change; drops it after the call.
    func updateCallCard(teams: Bool) {
        guard settings.showsCallCard, teams || isRecording else {
            callCard = nil
            cardActivity.source = nil
            return
        }
        let titles = meetingTitles(fromWindowTitles: services.devices.callWindowTitles())
        let source = titles + ["|"] + cardActivity.peopleOnScreen
        guard source != cardActivity.source else { return }
        cardActivity.source = source
        let vault = URL(fileURLWithPath: settings.vaultFolder)
        let people = cardActivity.peopleOnScreen
        let board = board
        Task.detached(priority: .utility) {
            guard let map = ProjectMap.load(vault: vault) else { return }
            let context = callContext(map: map, titles: titles, people: people)
            let notes = relatedNotes(vault: vault, map: map, project: context.project, meeting: context.meeting, people: people)
            let highlighted = CallCard.highlights(for: notes, in: vault)
            let made = CallCard(
                meeting: context.meeting, project: context.project, people: people, notes: notes,
                highlights: highlighted.first { !$0.highlights.isEmpty }?.highlights,
                tasks: callTasks(board.load(), project: context.project, people: people))
            await MainActor.run { [weak self] in
                guard let self, self.cardActivity.source == source else { return }
                var card = made
                // The briefing already written for this call stays (people appearing on screen remake the card)
                let key = self.briefingKey(card)
                if let done = self.cardActivity.briefings[key] { card.briefing = done; card.briefingState = .none }
                if self.callCard != card { self.callCard = card }
                if card.briefing == nil, self.settings.makesCallBriefing, !highlighted.allSatisfy({ $0.highlights.isEmpty }) || !card.tasks.isEmpty {
                    self.makeBriefing(card, notes: highlighted)
                }
            }
        }
    }

    private func briefingKey(_ card: CallCard) -> String {
        "\(card.meeting ?? "")|\(card.project?.tag ?? "")|\(today)"
    }

    /// Claude reads the notes' key parts and the open tasks, and writes a few lines (about 10 seconds).
    private func makeBriefing(_ card: CallCard, notes: [(note: RelatedNote, highlights: NoteHighlights)], again: Bool = false) {
        let key = briefingKey(card)
        guard again || !cardActivity.briefingsWorking.contains(key) else { return }
        cardActivity.briefingsWorking.insert(key)
        callCard?.briefingState = .working
        let prompt = Briefing.prompt(
            meeting: card.meeting, project: card.project, people: card.people, notes: notes, tasks: card.tasks,
            recorder: settings.recorderName, today: today, language: settings.notesLanguage)
        let assistant = settings.assistant
        Task { [weak self, secret = services.anthropic, processing = services.processing] in
            let result: Result<Briefing, Error>
            do {
                result = .success(Briefing.parse(try await processing.ask(prompt, secret: secret, model: "sonnet", timeout: 90, assistant: assistant)))
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            self.cardActivity.briefingsWorking.remove(key)
            switch result {
            case .success(let briefing) where !briefing.lines.isEmpty:
                self.cardActivity.briefings[key] = briefing
                AppLog.write("call briefing ready: \(card.meeting ?? card.project?.name ?? "?"), \(briefing.lines.count) lines")
                if let current = self.callCard, self.briefingKey(current) == key {
                    self.callCard?.briefing = briefing
                    self.callCard?.briefingState = .none
                }
            case .success:
                self.callCard?.briefingState = .failed("Claude didn't write any readable lines")
            case .failure(let error):
                AppLog.write("briefing failed: \(error.localizedDescription)")
                self.callCard?.briefingState = .failed(error.localizedDescription)
            }
        }
    }

    /// "Redo": a new briefing for the call in front, from the notes as they are now.
    func remakeBriefing() {
        guard let card = callCard else { return }
        cardActivity.briefings[briefingKey(card)] = nil
        callCard?.briefing = nil
        let vault = URL(fileURLWithPath: settings.vaultFolder)
        let notes = CallCard.highlights(for: card.notes, in: vault)
        makeBriefing(card, notes: notes, again: true)
    }

    func openVaultNote(_ path: String) {
        openNote(URL(fileURLWithPath: settings.vaultFolder).appendingPathComponent(path))
    }
}
