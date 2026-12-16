import Foundation

/// The language of what notchscribe writes for people to read: the notes, their "References" section, the name of the
/// transcript's file in the notes folder. The app itself speaks English. Chosen in the settings ("noteLanguage");
/// a settings file written before the choice existed means Italian, as everything was then.
public enum NoteLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case italian = "it"

    /// From the app's settings.json (absent key: Italian, the language of the notes written so far)
    public static func load(from file: URL = SharedSettings.file) -> NoteLanguage {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return .english }
        return (json["noteLanguage"] as? String).flatMap(NoteLanguage.init(rawValue:)) ?? .italian
    }

    /// Its name, in English, as the assistant is told to write in it
    public var name: String {
        switch self {
        case .english: "English"
        case .italian: "Italian"
        }
    }

    /// Its name in its own words, for the settings
    public var ownName: String {
        switch self {
        case .english: "English"
        case .italian: "Italiano"
        }
    }

    /// "Weekly sync (transcript).md": the word after a note's name in its transcript's name
    public var transcriptWord: String {
        switch self {
        case .english: "transcript"
        case .italian: "trascrizione"
        }
    }

    /// "Plan image 1.jpg": a picture without a caption, brought from Notion, is named after its note with this word
    public var imageWord: String {
        switch self {
        case .english: "image"
        case .italian: "immagine"
        }
    }

    /// The note's section with the links to its transcript and the other notes
    public var referencesHeading: String {
        switch self {
        case .english: "References"
        case .italian: "Riferimenti"
        }
    }

    /// Where the notes without a project go when the user chose nothing
    public var defaultInbox: String {
        switch self {
        case .english: "Meetings inbox"
        case .italian: "Inbox riunioni"
        }
    }

    /// Where the notes' pictures go when the user chose nothing
    public var defaultAttachments: String {
        switch self {
        case .english: "attachments"
        case .italian: "allegati"
        }
    }

    /// The titles of the note's sections, as the assistant is told to write them
    public var sections: (summary: String, attention: String, positions: String, conclusions: String, marked: String, actions: String) {
        switch self {
        case .english: ("Summary", "Points of attention", "Positions", "Conclusions", "Marked moments", "Action items")
        case .italian: ("Riassunto", "Punti di attenzione", "Posizioni", "Conclusioni", "Momenti segnati", "Action item")
        }
    }

    /// "From the call: 2026-11-10 - Refinement": how a task a call put on the board says where it comes from
    public var taskFromCall: String {
        switch self {
        case .english: "From the call: "
        case .italian: "Dalla call: "
        }
    }

    /// "Closed on 21/11/2026: …": the line at the end of a closed task's description
    public var taskClosedOn: String {
        switch self {
        case .english: "Closed on "
        case .italian: "Chiuso il "
        }
    }

    /// "from the call «2026-12-04 - Stand-up»": why a call closed a task
    public var taskClosedByCall: String {
        switch self {
        case .english: "from the call"
        case .italian: "dalla call"
        }
    }
}

/// The properties a call's note and transcript carry in their frontmatter. They are written in English; the Italian
/// names of the notes written before (`data`, `progetto`…) are still read.
public enum CallKey: String, CaseIterable, Sendable {
    case date, minutes, project, client, participants, meeting, transcript, note, status

    /// The name the notes written before 2026-12 used
    public var italian: String {
        switch self {
        case .date: "data"
        case .minutes: "minuti"
        case .project: "progetto"
        case .client: "cliente"
        case .participants: "partecipanti"
        case .meeting: "riunione"
        case .transcript: "trascrizione"
        case .note: "nota"
        case .status: "stato"
        }
    }

    /// Both names, the English one first
    public var names: [String] { [rawValue, italian] }

    /// `status` of a note the user approved
    public static let approved = "approved"
    /// The tag of a transcript in the notes folder, and of a call's note
    public static let transcriptTag = "transcript"
    public static let meetingTag = "meeting"

    /// The English name of a property written with its Italian one (or the same name, for any other property)
    public static func english(_ name: String) -> String {
        allCases.first { $0.italian == name }?.rawValue ?? name
    }

    /// The Italian status of the notes written before, in English
    static let englishStatuses = ["approvata": approved]
    /// The Italian tags notchscribe wrote before, in English: only these two (a tag the user made, even "approvata",
    /// stays as it is)
    static let englishTags = ["riunione": meetingTag, "trascrizione": transcriptTag]

    /// A tag in English when it is one of notchscribe's Italian tags (`riunione`, `trascrizione`); any other as it is.
    public static func englishTag(_ tag: String) -> String { englishTags[tag] ?? tag }

    /// A call's properties as written now: the Italian names (`data`, `progetto`…), status (`approvata`) and tags
    /// (`riunione`, `trascrizione`) of the notes written before become English; anything else stays as it is. An
    /// inline list keeps its quotes (`tags: ["riunione", 'x y']` → `tags: ["meeting", 'x y']`).
    public static func englishProperties(_ properties: [(key: String, value: PropertyValue)]) -> [(key: String, value: PropertyValue)] {
        properties.map { property in
            let key = english(property.key)
            switch (key, property.value) {
            case ("status", .text(let value)), ("status", .raw(let value)):
                return (key, .text(englishStatuses[value] ?? value))
            case ("tags", .raw(let value)) where value.hasPrefix("[") && value.hasSuffix("]"):
                let tags = value.dropFirst().dropLast().split(separator: ",").map { item -> String in
                    let tag = item.trimmingCharacters(in: .whitespaces)
                    guard tag.count >= 2, let quote = tag.first, quote == "\"" || quote == "'", tag.last == quote else {
                        return englishTag(tag)
                    }
                    return "\(quote)\(englishTag(String(tag.dropFirst().dropLast())))\(quote)"
                }
                return (key, .raw("[" + tags.joined(separator: ", ") + "]"))
            case ("tags", .list(let tags)):
                return (key, .list(tags.map(englishTag)))
            case ("tags", .text(let tag)):
                return (key, .text(englishTag(tag)))
            case ("tags", .raw(let tag)):
                return (key, .raw(englishTag(tag)))
            default:
                return (key, property.value)
            }
        }
    }
}

/// The headings and labels of the engine's transcript (transcript.md and its copy in the notes folder). Written in
/// English; the transcripts written before in Italian ("**Durata:**", "## Trascrizione"…) are still read.
public enum TranscriptFormat {
    public static let date = "**Date:**"
    public static let duration = "**Duration:**"
    public static let speakers = "**Speakers ("
    public static let otherNames = "**Other names on screen**"
    public static let generatedBy = "**Generated by:**"
    public static let speakerMapping = "## Speaker Mapping"
    public static let markers = "## Marked moments ⭐"
    public static let frames = "## Frames"
    public static let transcript = "## Transcript"
    public static let unnamed = "> Unnamed voices: "
    public static let mappingHeader = "| Voice | Name | How |"

    /// The same labels as the Italian transcripts wrote them
    public static let italian: [String: String] = [
        date: "**Data:**", duration: "**Durata:**", speakers: "**Hanno parlato (", otherNames: "**Altri nomi a schermo**",
        generatedBy: "**Generato da:**", markers: "## Momenti segnati ⭐", frames: "## Frame", transcript: "## Trascrizione",
        unnamed: "> Voci senza nome: ", mappingHeader: "| Voce | Nome | Come |",
    ]

    /// A label and its Italian form
    public static func forms(_ label: String) -> [String] { [label] + (italian[label].map { [$0] } ?? []) }

    /// A line of a transcript written before in Italian with its label in English ("**Durata:** 18m 51s" →
    /// "**Duration:** 18m 51s"); a line already in English, or with no label, stays as it is.
    public static func englishLine(_ line: String) -> String {
        if italian.keys.contains(where: { line.hasPrefix($0) }) { return line }
        guard let (english, form) = italian.first(where: { line.hasPrefix($0.value) }) else { return line }
        return english + line.dropFirst(form.count)
    }

    /// The first line starting with the label, in English or in Italian
    public static func line(_ label: String, in text: String) -> String? {
        let forms = forms(label)
        return text.components(separatedBy: "\n").first { line in forms.contains { line.hasPrefix($0) } }
    }

    /// What follows the label on its line ("18m 51s" after "**Duration:**")
    public static func value(_ label: String, in text: String) -> String? {
        guard let line = line(label, in: text), let form = forms(label).first(where: { line.hasPrefix($0) }) else { return nil }
        return String(line.dropFirst(form.count)).trimmingCharacters(in: .whitespaces)
    }

    /// Where a "## …" heading is in the text, in English or in Italian (the heading's own line)
    public static func heading(_ label: String, in text: String) -> Range<String.Index>? {
        forms(label).lazy.compactMap { text.range(of: "\n" + $0 + "\n") }.first
            ?? forms(label).lazy.compactMap { form in text.hasPrefix(form + "\n") ? text.range(of: form + "\n") : nil }.first
    }

    /// "Voice 2" (and the Italian "Voce 2" of the transcripts written before)
    public static func voiceLabel(_ number: Int) -> String { "Voice \(number)" }
}

/// The columns of the task board: written in English, as Backlog.md's; the Italian ones of the boards made before
/// are read as their English twin.
public enum BoardStatus {
    public static let todo = "To Do"
    public static let inProgress = "In Progress"
    public static let waiting = "Waiting"
    public static let done = "Done"
    public static let all = [todo, inProgress, waiting, done]

    public static let italian: [String: String] = [
        "Da fare": todo, "In corso": inProgress, "Aspetto da altri": waiting, "Fatto": done,
    ]

    /// The English column of a status written in English or in Italian (any other stays as it is)
    public static func english(_ status: String) -> String { italian[status] ?? status }
}
