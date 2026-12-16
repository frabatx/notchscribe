import EngineCore
import Foundation
import Testing

@Suite struct AssistantModelsTests {
    @Test func theNewestCopyOfCodexWins() {
        #expect(AssistantModels.version("codex-cli 0.177.4") == [0, 177, 4])
        #expect(AssistantModels.version("no version") == [])
        #expect(AssistantModels.isNewer([0, 177, 4], than: [0, 155, 1]))
        #expect(!AssistantModels.isNewer([0, 155, 1], than: [0, 155, 1]))
        #expect(AssistantModels.isNewer([1, 0], than: [0, 99, 9]))
        let copies: [(path: String, version: [Int])] = [
            ("/terminal/codex", [0, 155, 1]), ("/app/codex", [0, 177, 4]), ("/other/codex", [0, 177, 4]),
        ]
        #expect(AssistantModels.newest(copies) == "/app/codex")
        #expect(AssistantModels.newest([("/only/codex", [])]) == "/only/codex")
        #expect(AssistantModels.newest([]) == nil)
    }

    @Test func aModelTheCopyCannotUseIsReplacedByTheBestOneItShows() {
        let json = #"""
            {"models": [
              {"slug": "model-b", "visibility": "list", "priority": 2},
              {"slug": "hidden-a", "visibility": "hide", "priority": 1},
              {"slug": "model-c", "visibility": "list", "priority": 3}
            ]}
            """#
        let catalog = AssistantModels.codexCatalog(Data(json.utf8))
        #expect(catalog.map(\.slug) == ["hidden-a", "model-b", "model-c"])
        // In the catalog: Codex keeps its own
        #expect(AssistantModels.codexReplacement(for: "model-c", in: catalog) == nil)
        // Too new for this copy: the best model it shows
        #expect(AssistantModels.codexReplacement(for: "model-z", in: catalog) == "model-b")
        // In the catalog but refused by the server: the next one
        #expect(AssistantModels.codexReplacement(for: "model-b", in: catalog, failed: ["model-b"]) == "model-c")
        // Nothing configured: Codex's default, unless it failed
        #expect(AssistantModels.codexReplacement(for: nil, in: catalog) == nil)
        #expect(AssistantModels.codexReplacement(for: nil, in: catalog, failed: ["model-b"]) == "model-c")
        // No catalog: nothing to choose from
        #expect(AssistantModels.codexReplacement(for: "model-z", in: []) == nil)
        #expect(AssistantModels.codexCatalog(Data("not json".utf8)).isEmpty)
    }

    @Test func onlyAnErrorAboutTheModelIsAModelProblem() {
        #expect(AssistantModels.isModelProblem(
            #"{"type":"error","status":400,"error":{"message":"The 'model-z' model is not supported when using Codex with a ChatGPT account.","code":"model_not_found"}}"#))
        #expect(AssistantModels.isModelProblem("There's an issue with the selected model (model-z). It may not exist or you may not have access to it. not_found_error"))
        #expect(!AssistantModels.isModelProblem("did not finish in 1800 seconds"))
        #expect(!AssistantModels.isModelProblem("Not logged in · Please run /login"))
        #expect(!AssistantModels.isModelProblem("nota-bozza.md not found"))
    }
}
