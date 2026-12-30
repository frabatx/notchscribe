import Foundation

extension NotionClient {
    /// An explicit Settings action. The database belongs to the user. Never modify a
    /// view with the same name or change its filters, even after a partial setup.
    public func createCallViews(in dataSource: String) async throws -> [String] {
        let source = try await call("GET", "data_sources/\(dataSource)")
        guard let parent = source["parent"] as? [String: Any], let database = parent["database_id"] as? String,
              !database.isEmpty, let schema = NotionSchema(json: source) else {
            throw NotionError(status: 0, code: "", message: "Choose the original calls database.")
        }
        guard let project = schema.property("progetto"),
              let properties = source["properties"] as? [String: [String: Any]],
              let propertyID = properties[project.name]?["id"] as? String else {
            throw NotionError(status: 0, code: "", message: "Check the Project property before creating views.")
        }
        let existing = try await viewNames(database: database, dataSource: dataSource)
        var group: [String: Any] = ["type": project.type, "property_id": propertyID, "sort": ["type": "ascending"]]
        if project.type == "rich_text" {
            group["type"] = "text"
            group["group_by"] = "exact"
        }
        let views: [(String, [String: Any])] = [
            ("All calls", [:]),
            ("By project", ["configuration": ["type": "table", "group_by": group]]),
            ("No project", ["filter": ["property": project.name, project.type: ["is_empty": true]]])
        ]
        var made = [String]()
        for (name, options) in views where !existing.contains(name.lowercased()) {
            var payload = options
            payload["name"] = name
            payload["type"] = "table"
            payload["database_id"] = database
            payload["data_source_id"] = dataSource
            if let date = schema.property("data") {
                payload["sorts"] = [["property": date.name, "direction": "descending"]]
            }
            try await call("POST", "views", json: payload)
            made.append(name)
        }
        return made
    }

    private func viewNames(database: String, dataSource: String) async throws -> Set<String> {
        func normalized(_ id: String) -> String { id.lowercased().replacingOccurrences(of: "-", with: "") }
        let incomplete = NotionError(status: 0, code: "", message: "Cannot check existing views. Try again.")
        var names = Set<String>(), seen = Set<String>()
        var cursor: String?
        repeat {
            var parts = URLComponents()
            parts.path = "views"
            var query = [URLQueryItem(name: "database_id", value: database)]
            if let cursor { query.append(URLQueryItem(name: "start_cursor", value: cursor)) }
            parts.queryItems = query
            guard let path = parts.string?.replacingOccurrences(of: "+", with: "%2B") else { throw incomplete }
            let page = try await call("GET", path)
            guard let references = page["results"] as? [[String: Any]] else { throw incomplete }
            // List views can return only IDs. Resolve each before making the first write.
            for reference in references {
                var view = reference
                if view["name"] == nil || view["data_source_id"] == nil {
                    guard let id = reference["id"] as? String else { throw incomplete }
                    view = try await call("GET", "views/\(id)")
                }
                // A dashboard belongs to the container and has no single data source.
                if view["type"] as? String == "dashboard" { continue }
                guard let name = view["name"] as? String, let owner = view["data_source_id"] as? String else { throw incomplete }
                if normalized(owner) == normalized(dataSource) {
                    names.insert(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                }
            }
            cursor = page["next_cursor"] as? String
            if let cursor {
                guard !cursor.isEmpty, seen.insert(cursor).inserted else { throw incomplete }
            } else if page["has_more"] as? Bool == true { throw incomplete }
        } while cursor != nil
        return names
    }
}
