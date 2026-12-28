import Foundation

/// The evening check of the board. Once a day the app gives the assistant the open tasks and what happened since the
/// last check (calls and documents, work with Claude Code and Codex, commits: `evidence.py` of the skill tasks) and
/// gets back the tasks that look done, no longer needed or doubled. Nothing is closed by the check: the proposals
/// wait on the board until the user ticks them (closed) or says no (never proposed again).
public struct BoardCheck: Codable, Equatable, Sendable {
    public struct Proposal: Codable, Equatable, Identifiable, Sendable {
        /// TASK-n
        public var id: String
        /// "done", "superseded" or "duplicate" (the Italian "fatto", "superato", "doppione" of the checks made before)
        public var kind: String
        /// Written at the end of the task when it is closed: "commit a1b2c3 of 9/12 in the portal's repository"
        public var why: String
        /// Where it shows, for the user to judge
        public var proof: String

        public init(id: String, kind: String, why: String, proof: String) {
            self.id = id
            self.kind = kind
            self.why = why
            self.proof = proof
        }
    }

    public static let kinds = ["done", "superseded", "duplicate"]
    static let italianKinds = ["fatto": "done", "superato": "superseded", "doppione": "duplicate"]

    /// The kind in English, also for a proposal kept from before in Italian
    public static func englishKind(_ kind: String) -> String { italianKinds[kind.lowercased()] ?? kind.lowercased() }
    public static let fileName = "controllo-bacheca.json"

    /// The last check that finished: the next one looks from that moment on
    public var lastRun: Date?
    /// When the checks started (the first launch), before any finished: the first one is the evening after it
    public var started: Date?
    public var proposals: [Proposal] = []
    /// The tasks the user said no to: never proposed again
    public var dismissed: [String] = []
    /// Why the last check did not finish, for the board
    public var lastError: String?
    /// The last check that did not finish: only to wait a while before trying again (`lastRun` stays as it was, so
    /// the days not checked are looked at by the next check)
    public var lastAttempt: Date?
    /// The board folder the proposals and the "no"s are about: TASK-1 of another board is another task. Nil in a
    /// check saved before it was kept: taken as the board in use.
    public var board: String?

    public init(
        lastRun: Date? = nil, proposals: [Proposal] = [], dismissed: [String] = [], lastError: String? = nil,
        lastAttempt: Date? = nil, board: String? = nil, started: Date? = nil
    ) {
        self.lastRun = lastRun
        self.started = started
        self.proposals = proposals
        self.dismissed = dismissed
        self.lastError = lastError
        self.lastAttempt = lastAttempt
        self.board = board
    }

    public static func load(from url: URL) -> BoardCheck {
        guard let data = try? Data(contentsOf: url) else { return BoardCheck() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(BoardCheck.self, from: data)) ?? BoardCheck()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    /// Time for a check: once a day from `hour` on. A day missed (the Mac off or asleep at that hour) is checked at
    /// the first chance after. Never before a starting point (`start(at:)`): the first check is the evening after it.
    /// A check that did not finish is tried again, but not before `retryAfter` from `lastAttempt`.
    public static func isDue(
        now: Date, lastRun: Date?, lastAttempt: Date? = nil, hour: Int, retryAfter: TimeInterval = 2 * 3600,
        calendar: Calendar = .current
    ) -> Bool {
        guard let lastRun else { return false }
        if let lastAttempt, lastAttempt > lastRun, now.timeIntervalSince(lastAttempt) < retryAfter { return false }
        guard let todayAt = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now) else { return false }
        let latest = now >= todayAt ? todayAt : calendar.date(byAdding: .day, value: -1, to: todayAt) ?? todayAt
        return lastRun < latest
    }

    /// The first time (a new installation, at launch): the checks start from now, so the first one is the next
    /// evening and not a minute after launch, and none looks at what happened before. False when they had started
    /// already.
    public mutating func start(at date: Date) -> Bool {
        guard lastRun == nil, started == nil else { return false }
        started = date
        return true
    }

    /// Where the next check looks from, for `isDue` and `since`: the last finished check, or when the checks started
    public var startingPoint: Date? { lastRun ?? started }

    /// Whether the proposals and the "no"s are about the board in `folder`.
    public func isAbout(board folder: String) -> Bool { board == nil || board == folder }

    /// For the board in `folder`: the proposals and the "no"s about another board are dropped.
    public mutating func use(board folder: String) {
        if !isAbout(board: folder) {
            proposals = []
            dismissed = []
        }
        board = folder
    }

    /// Where the evidence starts ("yyyy-MM-dd HH:mm"): the exact time of the last finished check, or of the first
    /// launch (`startingPoint`), so neither the hours already checked nor what happened before the installation are
    /// looked at again; the days missed in between are all there, at most a week back (exactly 7 × 24 hours before
    /// now). Without a starting point, from now: nothing from before the app was first opened. The minute is cut,
    /// never rounded up (a few seconds looked at twice rather than one missed), except when cutting it would go past
    /// the week: then it is the next minute.
    public static func since(now: Date, lastRun: Date?, calendar: Calendar = .current) -> String {
        guard let lastRun else { return moment(now, calendar: calendar) }
        let weekAgo = now.addingTimeInterval(-7 * 24 * 3600)
        let start = max(lastRun, weekAgo)
        let cut = calendar.dateInterval(of: .minute, for: start)?.start ?? start
        return moment(cut < weekAgo ? cut.addingTimeInterval(60) : cut, calendar: calendar)
    }

    /// "yyyy-MM-dd HH:mm", as `evidence.py --from` takes it
    public static func moment(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return day(date, calendar: calendar) + String(format: " %02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The proposals whose task is still open: one closed by hand or by a call meanwhile drops out.
    public func pending(_ tasks: [BoardTask]) -> [(proposal: Proposal, task: BoardTask)] {
        proposals.compactMap { proposal in
            tasks.first { $0.id == proposal.id && !$0.isDone }.map { (proposal, $0) }
        }
    }

    /// A finished check: the new proposals join those still waiting (one per task, none the user said no to).
    /// `board`: the folder of the board it read, when known (the proposals about another board are dropped).
    public mutating func finished(_ new: [Proposal], open: [BoardTask], at date: Date, board folder: String? = nil) {
        if let folder { use(board: folder) }
        let openIDs = Set(open.filter { !$0.isDone }.map(\.id))
        proposals = proposals.filter { openIDs.contains($0.id) }
        for proposal in new where openIDs.contains(proposal.id) && !dismissed.contains(proposal.id)
            && !proposals.contains(where: { $0.id == proposal.id }) {
            proposals.append(proposal)
        }
        lastRun = date
        lastError = nil
        lastAttempt = nil
    }

    /// A check that did not finish: the days it should have looked at stay to be checked, and it is tried again
    /// later (see `isDue`), not at every look.
    public mutating func failed(_ error: String, at date: Date) {
        lastError = error
        lastAttempt = date
    }

    /// "No": the task stays open and is not proposed again.
    public mutating func dismiss(_ id: String) {
        proposals.removeAll { $0.id == id }
        if !dismissed.contains(id) { dismissed.append(id) }
    }

    /// Closed: the proposal is done with.
    public mutating func closed(_ id: String) {
        proposals.removeAll { $0.id == id }
    }
}

/// What the assistant is asked in the evening: the open tasks, one line each, and the evidence of the period.
public func boardCheckPrompt(
    tasks: [BoardTask], evidence: String, person: String, from: String, to: String, limit: Int = 200,
    language: NoteLanguage = .english, notesOnly: Bool = false
) -> String {
    let sources = notesOnly ? "approved meeting notes only" :
        "the calls and documents, the work done with Claude Code and Codex (what was asked, the commits, the outcomes) and the commits in the projects' repositories"
    let open = tasks.filter { !$0.isDone }.sorted { ($0.created, $0.number) > ($1.created, $1.number) }.prefix(limit)
    let list = open.map { task in
        let people = task.assignees.isEmpty ? "" : " · for \(task.assignees.joined(separator: ", "))"
        let project = task.labels.first.map { " · project \($0)" } ?? ""
        return "- \(task.id) · \(task.title)\(people)\(project) · since \(task.created.prefix(10)) · \(task.status)"
    }.joined(separator: "\n")
    return """
        Evening check of \(person)'s task board. Below are the tasks still open and the evidence of what happened \
        from \(from) to \(to): \(sources).

        Find the tasks this evidence CLEARLY shows as:
        - done: there is proof it was done (a commit, a document, a delivery sent, a call that calls it finished);
        - superseded: a call or a session decided otherwise, or that it is no longer needed;
        - duplicate: another open task says the same thing (same project and person). Propose closing the older or \
        the less precise one and write «duplicate of TASK-n» as the reason.
        Rules: mentioned does not mean done; work started or in progress is not done; another person's task is done \
        only if the evidence says they did it. When in doubt leave it out: one proposal less is better than a wrong \
        one. At most 15 proposals. Write "why" and "proof" in \(language.name), the language of the tasks.

        Answer ONLY with this JSON, no other text:
        {"closes": [{"id": "TASK-n", "kind": "done|superseded|duplicate", \
        "why": "<the reason to write in the task: one short line with the date and the source of the proof, for \
        example «commit a1b2c3 of 9/12 in the portal's repository», «decided not to do it in the call of 9/12 with \
        Elio» or «duplicate of TASK-n»; without saying it comes from this check>", \
        "proof": "<where it shows: the note, the session or the commit, with the words of the proof if needed>"}]}
        If no task is clearly closed: {"closes": []}

        # Open tasks

        \(list.isEmpty ? "none" : list)

        \(evidence)
        """
}

/// The proposals in the assistant's answer: only open tasks of the board, once each.
public func boardCheckProposals(_ answer: String, open tasks: [BoardTask]) -> [BoardCheck.Proposal]? {
    struct Answer: Decodable {
        struct Close: Decodable {
            var id: String
            var kind: String?
            var why: String?
            var proof: String?
        }

        var closes: [Close]
    }
    guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"), start < end,
          let decoded = try? JSONDecoder().decode(Answer.self, from: Data(answer[start...end].utf8))
    else { return nil }
    let open = Set(tasks.filter { !$0.isDone }.map(\.id))
    var seen = Set<String>()
    return decoded.closes.compactMap { close in
        let id = close.id.trimmingCharacters(in: .whitespaces).uppercased()
        let why = close.why?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard open.contains(id), !why.isEmpty, seen.insert(id).inserted else { return nil }
        let kind = close.kind.map(BoardCheck.englishKind).flatMap { BoardCheck.kinds.contains($0) ? $0 : nil } ?? "done"
        return BoardCheck.Proposal(
            id: id, kind: kind, why: why, proof: close.proof?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }
}
