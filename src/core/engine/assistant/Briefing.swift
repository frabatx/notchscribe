import Foundation

/// The parts of a note worth seeing before the next call: the first lines of its summary, its decisions and its
/// action items (most call notes have them: 95 and 54 notes of the vault on 30/10).
public struct NoteHighlights: Equatable, Sendable {
    public var summary: String?
    public var decisions: [String]
    public var actions: [String]

    public var isEmpty: Bool { summary == nil && decisions.isEmpty && actions.isEmpty }

    public init(summary: String?, decisions: [String], actions: [String]) {
        self.summary = summary
        self.decisions = decisions
        self.actions = actions
    }
}

public func noteHighlights(_ markdown: String) -> NoteHighlights {
    var highlights = NoteHighlights(summary: nil, decisions: [], actions: [])
    var section = ""
    var summary: [String] = []
    for raw in markdown.components(separatedBy: "\n") {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("## ") || line.hasPrefix("### ") {
            section = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces).lowercased()
            continue
        }
        guard !line.isEmpty, !line.hasPrefix("!["), !line.hasPrefix("|") else { continue }
        let isItem = line.hasPrefix("- ") || line.hasPrefix("* ")
        // The notes' sections in English or in Italian
        if ["summary", "riassunto", "sintesi"].contains(where: section.hasPrefix) {
            if !isItem, summary.joined().count < 300 { summary.append(cleaned(line)) }
        } else if section.hasPrefix("decision"), isItem {
            highlights.decisions.append(cleaned(line))
        } else if ["action item", "next steps", "tasks", "prossimi passi", "compiti"].contains(where: section.hasPrefix), isItem,
                  !line.hasPrefix("- [x]") {
            highlights.actions.append(cleaned(line))
        }
    }
    if !summary.isEmpty {
        let text = summary.joined(separator: " ")
        // Whole sentences, up to about 300 characters
        var cut = text
        if text.count > 300, let end = text.prefix(300).range(of: ". ", options: .backwards) { cut = String(text[..<end.lowerBound]) + "." }
        highlights.summary = cut
    }
    return highlights
}

/// A list item or a line as plain text: no checkbox, no bold, links as their words.
func cleaned(_ line: String) -> String {
    var text = line
    for prefix in ["- [ ] ", "- [x] ", "- ", "* "] where text.hasPrefix(prefix) {
        text = String(text.dropFirst(prefix.count))
        break
    }
    text = text.replacingOccurrences(of: #"\[\[([^\]|]+)\|([^\]]+)\]\]"#, with: "$2", options: .regularExpression)
    text = text.replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "$1", options: .regularExpression)
    text = text.replacingOccurrences(of: "**", with: "")
    return text.trimmingCharacters(in: .whitespaces)
}

/// What Claude says to keep in mind entering a call, a few lines of four kinds.
public struct Briefing: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case whereWeWere = "↩︎", open = "⏳", say = "💬", careful = "⚠︎"
    }

    public struct Line: Equatable, Sendable, Identifiable {
        public var id: String { kind.rawValue + text }
        public var kind: Kind
        public var text: String
    }

    public var lines: [Line]

    /// The request for `claude -p`: everything it needs is in it (notes' key parts, open tasks), so no tools.
    public static func prompt(
        meeting: String?, project: ProjectMap.Project?, people: [String], notes: [(note: RelatedNote, highlights: NoteHighlights)],
        tasks: [BoardTask], recorder: String, today: String, language: NoteLanguage = .english
    ) -> String {
        var material: [String] = []
        for (note, highlights) in notes where !highlights.isEmpty {
            var block = ["### \(note.date) · \(note.title) (\(note.reason))"]
            if let summary = highlights.summary { block.append("Summary: \(summary)") }
            if !highlights.decisions.isEmpty { block.append("Decisions:\n" + highlights.decisions.prefix(8).map { "- \($0)" }.joined(separator: "\n")) }
            if !highlights.actions.isEmpty { block.append("Action items:\n" + highlights.actions.prefix(12).map { "- \($0)" }.joined(separator: "\n")) }
            material.append(block.joined(separator: "\n"))
        }
        let openTasks = tasks.prefix(12).map { task in
            "- \(task.title) (for \(task.assignees.joined(separator: ", ")), \(task.status)\(task.due.map { ", by \($0)" } ?? ""))"
        }
        return """
            Today is \(today). \(recorder) is joining a call\(meeting.map { " «\($0)»" } ?? "")\
            \(project.map { ", project \($0.name)\($0.client.isEmpty ? "" : " (\($0.client))")" } ?? "")\
            \(people.isEmpty ? "" : ", with \(people.joined(separator: ", "))").
            Here are their latest related notes and the open tasks on their board:

            \(material.isEmpty ? "(no related note)" : material.joined(separator: "\n\n"))

            Open tasks:
            \(openTasks.isEmpty ? "- none" : openTasks.joined(separator: "\n"))

            Write a briefing to read in 20 seconds, to be on top of things: at most 8 lines, each at most 140 \
            characters, each starting with one of these signs:
            ↩︎ where you left off · ⏳ what is still open or to be checked (with whom) · 💬 what to say or ask in this \
            call · ⚠︎ what to watch out for.
            Only facts that are in the material, with the date when it helps (29/10). No introductions: only the \
            lines. Write in \(language.name).
            """
    }

    public static func parse(_ answer: String) -> Briefing {
        let lines = answer.components(separatedBy: "\n").compactMap { raw -> Line? in
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^[-*] ", with: "", options: .regularExpression)
            for kind in Kind.allCases {
                // "⚠︎" may come as "⚠️" or a bare "⚠"
                let marks = [kind.rawValue, kind.rawValue.replacingOccurrences(of: "\u{FE0E}", with: "\u{FE0F}"),
                             kind.rawValue.replacingOccurrences(of: "\u{FE0E}", with: "")]
                if let mark = marks.first(where: { line.hasPrefix($0) }) {
                    let text = line.dropFirst(mark.count).trimmingCharacters(in: .whitespaces)
                    return text.isEmpty ? nil : Line(kind: kind, text: text)
                }
            }
            return nil
        }
        return Briefing(lines: Array(lines.prefix(8)))
    }
}

/// The open tasks that matter for a call: of its project, or of the people in it.
public func callTasks(_ tasks: [BoardTask], project: ProjectMap.Project?, people: [String]) -> [BoardTask] {
    tasks.filter { task in
        !task.isDone
            && ((project.map { !$0.tag.isEmpty && task.labels.contains($0.tag) } ?? false)
                || people.contains { person in task.isAssigned(to: person) })
    }
    .sorted { ($0.due ?? "9999", $0.number) < ($1.due ?? "9999", $1.number) }
}

