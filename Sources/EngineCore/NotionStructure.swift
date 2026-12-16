import Foundation

/// The structure notchscribe proposes on Notion: four linked databases under a page shared with the integration.
/// Calls (a page per call), Projects, People, Decisions; the counts and the dates that fill themselves (rollups).
/// The guide builds it with one click, as it was first built by hand on 24/11/2026. The structures built before
/// 2026-12 have Italian names (Call, Progetti, Persone, Decisioni; decisions "Presa", "Rimandata", "Aperta"): they
/// are still found and written into.
public enum NotionStructure {
    public static let names = ["Calls", "Projects", "People", "Decisions"]
    /// The names of the calls' database, the English one first
    public static let callsNames = ["Calls", "Call"]

    /// The database of the calls of a structure, in English or in Italian
    public static func isCalls(_ name: String) -> Bool { callsNames.contains(name) }

    /// The options of a decision's status in a new structure: taken, postponed, open
    public static let decisionOptions = ["taken": "Taken", "postponed": "Postponed", "open": "Open"]
    /// The same in the structures built before
    static let italianDecisionOptions = ["taken": "Presa", "postponed": "Rimandata", "open": "Aperta"]
    static let italianStatuses = ["presa": "taken", "rimandata": "postponed", "aperta": "open"]

    /// The option for a decision's status ("taken", "postponed", "open", or the Italian "presa"…): the Italian one
    /// when the database has the Italian options, the English one otherwise; unknown: open.
    public static func decisionOption(_ status: String, among options: [String]) -> String {
        let lowered = status.lowercased()
        let key = italianStatuses[lowered] ?? (decisionOptions[lowered] != nil ? lowered : "open")
        let italian = Set(italianDecisionOptions.values.map { $0.lowercased() })
        let english = Set(decisionOptions.values.map { $0.lowercased() })
        let usesItalian = options.contains { italian.contains($0.lowercased()) } && !options.contains { english.contains($0.lowercased()) }
        return (usesItalian ? italianDecisionOptions : decisionOptions)[key]!
    }

    /// The pages the integration can see (shared with it, or inside those): where the structure can go.
    public static func pages(_ client: NotionClient) async throws -> [(id: String, title: String)] {
        let found = try await client.call("POST", "search", json: [
            "filter": ["property": "object", "value": "page"], "page_size": 100,
            "sort": ["timestamp": "last_edited_time", "direction": "descending"],
        ])
        return (found["results"] as? [[String: Any]] ?? []).compactMap { page in
            guard let id = page["id"] as? String,
                  // The pages of a database are rows, not places for a structure
                  (page["parent"] as? [String: Any])?["type"] as? String != "data_source_id"
            else { return nil }
            let properties = page["properties"] as? [String: [String: Any]] ?? [:]
            let title = properties.values.first { $0["type"] as? String == "title" }.map { plainText($0["title"]) } ?? ""
            return (id, title.isEmpty ? "Untitled" : title)
        }
    }

    /// The structure already there: the "Calls" database ("Call" in the structures built before) that links projects
    /// and people (its data source).
    public static func existing(_ client: NotionClient) async throws -> String? {
        for source in try await client.dataSources() where isCalls(source.name) {
            let schema = try await client.schema(of: source.id)
            if schema.related("progetto") != nil, schema.related("partecipanti") != nil { return source.id }
        }
        return nil
    }

    /// Builds the four databases in `page`; returns the data source of "Calls", where the notes go.
    public static func build(in page: String, client: NotionClient) async throws -> String {
        func select(_ options: [(String, String)]) -> [String: Any] {
            ["type": "select", "select": ["options": options.map { ["name": $0.0, "color": $0.1] }]]
        }
        func relation(_ target: String, back: String) -> [String: Any] {
            ["type": "relation", "relation": ["data_source_id": target, "dual_property": ["synced_property_name": back]]]
        }
        let text: [String: Any] = ["type": "rich_text", "rich_text": [String: Any]()]
        func rollup(_ relation: String, _ property: String, _ function: String) -> [String: Any] {
            ["type": "rollup", "rollup": ["function": function, "relation_property_name": relation, "rollup_property_name": property]]
        }

        let projects = try await database(client, in: page, title: "Projects", properties: [
            "Name": ["type": "title", "title": [String: Any]()],
            "Client": select([]),
            "Status": select([("Active", "green"), ("Paused", "yellow"), ("Closed", "gray")]),
            "Tag": text,
        ])
        let people = try await database(client, in: page, title: "People", properties: [
            "Name": ["type": "title", "title": [String: Any]()],
            "Company": select([]),
            "Role": text,
            "Email": ["type": "email", "email": [String: Any]()],
            "Projects": relation(projects, back: "People"),
        ])
        let calls = try await database(client, in: page, title: "Calls", properties: [
            "Title": ["type": "title", "title": [String: Any]()],
            "Date": ["type": "date", "date": [String: Any]()],
            "Minutes": ["type": "number", "number": [String: Any]()],
            "Project": relation(projects, back: "Calls"),
            "People": relation(people, back: "Calls"),
            "Meeting": text,
            "Tags": ["type": "multi_select", "multi_select": ["options": [[String: Any]]()]],
            "Recording": text,
        ])
        let decisions = try await database(client, in: page, title: "Decisions", properties: [
            "Decision": ["type": "title", "title": [String: Any]()],
            "Status": select([("Taken", "green"), ("Postponed", "yellow"), ("Open", "orange")]),
            "Call": relation(calls, back: "Decisions"),
            "Project": relation(projects, back: "Decisions"),
            "Details": text,
        ])
        // The columns that count and date by themselves, once the relations are there
        try await client.call("PATCH", "data_sources/\(projects)", json: ["properties": [
            "Number of calls": rollup("Calls", "Title", "count"),
            "Total minutes": rollup("Calls", "Minutes", "sum"),
            "Last call": rollup("Calls", "Date", "latest_date"),
        ]])
        try await client.call("PATCH", "data_sources/\(people)", json: ["properties": [
            "Number of calls": rollup("Calls", "Title", "count"),
            "Last call": rollup("Calls", "Date", "latest_date"),
        ]])
        try await client.call("PATCH", "data_sources/\(calls)", json: ["properties": [
            "Client": rollup("Project", "Client", "show_unique"),
        ]])
        try await client.call("PATCH", "data_sources/\(decisions)", json: ["properties": [
            "When": rollup("Call", "Date", "latest_date"),
        ]])
        return calls
    }

    /// A database in `page`, with its first data source: the data source's id.
    private static func database(
        _ client: NotionClient, in page: String, title: String, properties: [String: Any]
    ) async throws -> String {
        let created = try await client.call("POST", "databases", json: [
            "parent": ["type": "page_id", "page_id": page],
            "title": [richText(title)],
            "initial_data_source": ["properties": properties],
        ])
        guard let source = (created["data_sources"] as? [[String: Any]])?.first?["id"] as? String else {
            throw NotionError(status: 0, code: "", message: "database “\(title)” created without a data source")
        }
        return source
    }
}
