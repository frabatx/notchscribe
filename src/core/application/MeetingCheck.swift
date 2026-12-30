import Foundation
import EngineCore

/// A blind lookup. Only the search result contains the random answer and the time.
/// The assistant can supply a query, never a path, executable, or destination.
package enum MeetingCheck {
    private struct Answer: Decodable {
        let code: String
        let seconds: Int
    }

    private static func json(_ text: String) -> Data {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { $0.isNewline })
        if lines.count >= 3, let first = lines.first, ["```", "```json"].contains(first.lowercased()), lines.last == "```" {
            return Data(lines.dropFirst().dropLast().joined(separator: "\n").utf8)
        }
        return Data(text.utf8)
    }

    package static func run(plain: Bool, ask: ((String) async throws -> String)?) async throws -> String {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("notchscribe-check-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let library = root.appendingPathComponent("Calls")
        let code = String(UUID().uuidString.prefix(8))
        let seconds = Int.random(in: 61...179)
        let time = String(format: "%02d:%02d", seconds / 60, seconds % 60)
        let map = ProjectMap(projects: [])
        for project in ["Orbit", "Lunar"] {
            let phrase = project == "Orbit" ? code : "POSTPONED"
            let call = TransferCall(id: project, title: project + " briefing", folder: "Inbox",
                properties: [("date", .raw("2026-03-10")), ("project", .text(project)), ("participants", .list(["Sam"]))],
                body: "# Briefing\n\nCheck the release schedule.",
                transcript: "## Transcript\n\n**Sam** [\(time)]\n: The launch code is \(phrase).\n")
            _ = try writeCall(call, to: library, plain: plain, attachments: "Images", inbox: "Inbox",
                              map: map, createBase: false)
        }
        var settings = SharedSettings.load(folders: UserFolders(home: root, applicationSupport: root,
            recordings: root, documents: root))
        settings.notes = library
        settings.destination = plain ? .folder : .obsidian
        let query: String
        if let ask {
            query = try await ask("""
                Meeting search exercise. Find the launch code for the Orbit project in a fictional call.
                Return only a single JSON object for the meetings search command. Use exactly three fields:
                project (the exact project name), query (the single word launch), transcripts (boolean true).
                Do not use tools or read files. The app will run this query on the sample only.
                """)
        } else { query = #"{"project":"Orbit","query":"launch","transcripts":true}"# }
        guard let data = try? MeetingSearch.response(json(query), settings: settings),
              let page = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let matches = page["results"] as? [[String: Any]], matches.count == 1,
              let quotes = matches[0]["quotes"] as? [[String: Any]], quotes.first?["time"] as? Int == seconds,
              (quotes.first?["text"] as? String)?.contains(code) == true else {
            throw ProjectIssue("The search did not return the correct sample. Try again.")
        }
        if let ask {
            let reply = try await ask("""
                Meeting search result. What launch code did Sam give for Orbit and at what time?
                Return only a JSON object with code (string) and seconds (integer, the quote's time).
                Do not use tools or read files. Use only these fictional results.
                \(String(decoding: data, as: UTF8.self))
                """)
            guard let answer = try? JSONDecoder().decode(Answer.self, from: json(reply)),
                  answer.code.uppercased() == code, answer.seconds == seconds else {
                throw ProjectIssue("The assistant did not return the sample code and timestamp. Try again.")
            }
        }
        return "Found Orbit · Sam · " + time + " · " + code
    }
}
