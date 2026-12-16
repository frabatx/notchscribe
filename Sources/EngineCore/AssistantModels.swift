import Foundation

/// The assistants' models: which copy of Codex to use and which model to ask for, so a model the copy can't use (the
/// one in ~/.codex/config.toml, too new for an old copy) doesn't stop the notes, the tasks and the evening check.
public enum AssistantModels {
    /// One model of Codex's catalog (`codex debug models`): `listed` when Codex shows it in its menu.
    public struct CodexModel: Equatable, Sendable {
        public let slug: String
        public let listed: Bool

        public init(slug: String, listed: Bool) {
            self.slug = slug
            self.listed = listed
        }
    }

    /// The numbers of a version ("codex-cli 0.177.4" → [0, 177, 4]); empty when there is none.
    public static func version(_ text: String) -> [Int] {
        guard let range = text.range(of: #"\d+(\.\d+)+"#, options: .regularExpression) else { return [] }
        return text[range].split(separator: ".").compactMap { Int($0) }
    }

    /// `a` comes after `b` ([0, 177, 4] after [0, 155, 1]; a missing number counts as 0).
    public static func isNewer(_ a: [Int], than b: [Int]) -> Bool {
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// The newest of the copies found, with its version; with equal versions the first one in the list.
    public static func newest(_ copies: [(path: String, version: [Int])]) -> String? {
        var best: (path: String, version: [Int])?
        for copy in copies where best == nil || isNewer(copy.version, than: best!.version) { best = copy }
        return best?.path
    }

    /// Codex's catalog from the JSON of `codex debug models`, best first (its own order, "priority").
    public static func codexCatalog(_ data: Data) -> [CodexModel] {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let models = json["models"] as? [[String: Any]]
        else { return [] }
        return models
            .compactMap { model -> (priority: Int, model: CodexModel)? in
                guard let slug = model["slug"] as? String, !slug.isEmpty else { return nil }
                return (model["priority"] as? Int ?? Int.max, CodexModel(slug: slug, listed: model["visibility"] as? String == "list"))
            }
            .sorted { $0.priority < $1.priority }
            .map(\.model)
    }

    /// The model to ask Codex for instead of its own: nil when the configured one is in the catalog (or nothing is
    /// configured, or the catalog couldn't be read), otherwise the best model Codex shows that hasn't failed yet.
    public static func codexReplacement(for configured: String?, in catalog: [CodexModel], failed: Set<String> = []) -> String? {
        guard !catalog.isEmpty else { return nil }
        if let configured, !failed.contains(configured), catalog.contains(where: { $0.slug == configured }) { return nil }
        if configured == nil, failed.isEmpty { return nil }
        let usable = catalog.filter { !failed.contains($0.slug) && $0.slug != configured }
        return (usable.first { $0.listed } ?? usable.first)?.slug
    }

    /// The assistant refused the model (not in the account's catalog, unknown, retired), not the request: worth
    /// asking again with another model.
    public static func isModelProblem(_ message: String) -> Bool {
        let text = message.lowercased()
        if text.contains("model_not_found") || text.contains("model_not_in_accessible_catalog") || text.contains("invalid model")
            || text.contains("unknown model")
        { return true }
        guard text.contains("model") else { return false }
        return ["not supported", "is not available", "not available for", "does not exist", "may not exist", "not_found_error",
                "no access to model", "issue with the selected model"]
            .contains { text.contains($0) }
    }
}
