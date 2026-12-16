import Foundation

/// What is known of a call, written as properties of its transcript and of its note in the vault, so that Obsidian
/// (Bases, search) can filter them: day, time, length, project, client, who spoke, which meeting.
public struct CallFacts: Equatable, Sendable {
    public var date: String
    /// "11:23"
    public var time: String?
    public var minutes: Int?
    public var project: String?
    public var client: String?
    public var people: [String]
    /// The Teams meeting, as its window is titled
    public var meeting: String?

    public init(
        date: String, time: String? = nil, minutes: Int? = nil, project: String? = nil, client: String? = nil,
        people: [String] = [], meeting: String? = nil
    ) {
        self.date = date
        self.time = time
        self.minutes = minutes
        self.project = project
        self.client = client
        self.people = people
        self.meeting = meeting
    }
}

/// The facts of a recorded call. `folderName` is the recording's ("2026-11-09 11-23-22"): it gives day and time;
/// `notePath`, where its note is in the notes folder, gives the project; `windowTitles`, the Teams windows seen
/// during the call, the meeting.
public func callFacts(
    transcript engine: String, folderName: String, notePath: String, windowTitles: [String], map: ProjectMap
) -> CallFacts {
    let clock = folderName.dropFirst(11).prefix(5)
    let time = folderName.count >= 16 && clock.range(of: #"^\d\d-\d\d$"#, options: .regularExpression) != nil
        ? clock.replacingOccurrences(of: "-", with: ":") : nil
    let people = callSpeakers(engine)
    let project = map.project(ofNote: notePath)
    // "NOVA (test client, with Lucio)" → "NOVA": short, to filter by
    let client = project.map { $0.client.components(separatedBy: " (")[0].trimmingCharacters(in: .whitespaces) }
    let meeting = callContext(map: map, titles: meetingTitles(fromWindowTitles: windowTitles), people: people).meeting
    return CallFacts(
        date: String(folderName.prefix(10)), time: time, minutes: callMinutes(engine), project: project?.name,
        client: client?.isEmpty == false ? client : nil, people: people,
        meeting: meeting.map { fullMeetingTitle($0, windowTitles: windowTitles) })
}

/// The meeting's whole name from its Teams window: "[INT] ACME | Weekly sync | Contoso | x@example.com" is the meeting
/// "[INT] ACME | Weekly sync" of the organization Contoso, seen from that account.
public func fullMeetingTitle(_ meeting: String, windowTitles: [String]) -> String {
    guard let title = windowTitles.map(teamsCallTitle).first(where: { $0.hasPrefix(meeting + " | ") }) else { return meeting }
    let parts = title.components(separatedBy: " | ")
    guard parts.count > 3, parts.last?.contains("@") == true else { return meeting }
    return parts.dropLast(2).joined(separator: " | ")
}

/// Who spoke, from the transcript's "**Speakers (N):**" line: the names only, not the voices left unnamed.
public func callSpeakers(_ engine: String) -> [String] {
    guard let line = TranscriptFormat.line(TranscriptFormat.speakers, in: engine), let colon = line.range(of: ":**")
    else { return [] }
    return line[colon.upperBound...].split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter(isPersonName)
}

/// A name, not a voice the engine or vidscribe could not name ("Voice 2", "SPEAKER_03", "M1", "?").
public func isPersonName(_ name: String) -> Bool {
    !name.isEmpty && !["?", "—", "-"].contains(name)
        && name.range(of: #"^(Voice \d+|Voce \d+|SPEAKER_\d+|[MS]\d+)$"#, options: .regularExpression) == nil
}

/// The call's length in minutes, from the transcript's "**Duration:**" line.
public func callMinutes(_ engine: String) -> Int? {
    TranscriptFormat.value(TranscriptFormat.duration, in: engine).flatMap(minutes(fromDuration:))
}

/// "1h 2m 3s", "18m 51s", "45 min", "~01:13:51", "2:46:27": rounded to the minute, at least 1.
public func minutes(fromDuration text: String) -> Int? {
    var seconds = 0.0
    var found = false
    let units = try! NSRegularExpression(pattern: #"(\d+(?:[.,]\d+)?)\s*(h|min|m|s)\b"#)
    for match in units.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let number = Range(match.range(at: 1), in: text), let unit = Range(match.range(at: 2), in: text),
              let value = Double(text[number].replacingOccurrences(of: ",", with: "."))
        else { continue }
        seconds += value * (text[unit] == "h" ? 3600 : text[unit] == "s" ? 1 : 60)
        found = true
    }
    if !found, let clock = text.range(of: #"\d+:\d{2}(:\d{2})?"#, options: .regularExpression) {
        let parts = text[clock].split(separator: ":").compactMap { Double($0) }
        seconds = parts.count == 3 ? parts[0] * 3600 + parts[1] * 60 + parts[2] : parts[0] * 60 + parts[1]
        found = true
    }
    return found ? max(1, Int((seconds / 60).rounded())) : nil
}

/// The value of a property, as written in a note's frontmatter.
public enum PropertyValue: Equatable, Sendable {
    /// Written as it is: a date, a number, `[a, b]`
    case raw(String)
    /// A text, in quotes when it needs them
    case text(String)
    /// A list of texts, one per line
    case list([String])
}

/// The properties of a call that its transcript and its note share. "date" has the time too (2026-11-09T11:23,
/// Obsidian's "date & time"), so that the calls of one day sort in their order.
public func callProperties(_ facts: CallFacts) -> [(key: String, value: PropertyValue)] {
    let when = facts.time.map { "\(facts.date)T\($0)" } ?? facts.date
    var properties: [(key: String, value: PropertyValue)] = [(CallKey.date.rawValue, .raw(when))]
    if let minutes = facts.minutes { properties.append((CallKey.minutes.rawValue, .raw(String(minutes)))) }
    if let project = facts.project { properties.append((CallKey.project.rawValue, .text(project))) }
    if let client = facts.client { properties.append((CallKey.client.rawValue, .text(client))) }
    if !facts.people.isEmpty { properties.append((CallKey.participants.rawValue, .list(facts.people))) }
    if let meeting = facts.meeting { properties.append((CallKey.meeting.rawValue, .text(meeting))) }
    return properties
}

/// A text as a YAML value: as it is when it reads back the same, otherwise in double quotes.
public func yamlText(_ text: String) -> String {
    let plain = text.range(of: #"^[\p{L}\p{N}][^:#\[\]{},"'\n]*$"#, options: .regularExpression) != nil
        && text.range(of: #"^(\d+([.,]\d+)?|true|false|yes|no|on|off|null|\d{4}-\d{2}-\d{2}.*)$"#,
                      options: [.regularExpression, .caseInsensitive]) == nil
        && !text.hasSuffix(" ")
    if plain { return text }
    return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

/// The note with these properties in its frontmatter: each one takes the place of the property with the same name
/// (or with its Italian name, for the call's properties written before in Italian: `data` becomes `date`), or is
/// added at the end; the others stay as they are. A note without frontmatter gets one.
public func settingProperties(_ markdown: String, _ properties: [(key: String, value: PropertyValue)]) -> String {
    func lines(_ key: String, _ value: PropertyValue) -> [String] {
        switch value {
        case .raw(let text): return ["\(key): \(text)"]
        case .text(let text): return ["\(key): \(yamlText(text))"]
        case .list(let items): return ["\(key):"] + items.map { "  - \(yamlText($0))" }
        }
    }
    var entries: [(key: String?, lines: [String])] = []
    var rest = markdown
    let frontmatter = try! NSRegularExpression(pattern: #"\A---\n((?:.*?\n)?)---[ \t]*(?:\n|\z)"#, options: .dotMatchesLineSeparators)
    let topKey = try! NSRegularExpression(pattern: #"^([^\s#\-][^:]*):(?:\s|$)"#)
    if let match = frontmatter.firstMatch(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)),
       let whole = Range(match.range, in: markdown), let inside = Range(match.range(at: 1), in: markdown) {
        rest = String(markdown[whole.upperBound...])
        for line in markdown[inside].split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init) {
            if let key = topKey.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
                .flatMap({ Range($0.range(at: 1), in: line) }).map({ line[$0].trimmingCharacters(in: .whitespaces) }) {
                entries.append((key, [line]))
            } else if entries.isEmpty {
                entries.append((nil, [line]))
            } else {
                entries[entries.count - 1].lines.append(line)
            }
        }
    } else {
        rest = "\n" + markdown
    }
    for property in properties {
        let new = lines(property.key, property.value)
        let italian = CallKey(rawValue: property.key)?.italian
        if let index = entries.firstIndex(where: { $0.key == property.key || ($0.key != nil && $0.key == italian) }) {
            entries[index].lines = new
        } else {
            entries.append((property.key, new))
        }
    }
    return "---\n" + entries.flatMap(\.lines).map { $0 + "\n" }.joined() + "---\n" + rest
}
