import EngineCore
import Foundation

extension Processing {
    /// Return proposals for the board that was read. Applying them is a separate user action.
    package func reviewBoard(
        _ board: TaskBoard, from: String, to: String, person: String, language: NoteLanguage,
        secret: any SecretStore, assistant: String?
    ) async throws -> (proposals: [BoardCheck.Proposal], tasks: [BoardTask]) {
        // A board that can't be read fails the check (it is not "nothing open")
        let tasks = try await Task.detached(priority: .utility) { try board.loadChecked() }.value
        // Nothing open: nothing to ask, and the day counts as checked
        guard tasks.contains(where: { !$0.isDone }) else {
            log("board check: no open tasks, the assistant is not asked")
            return ([], tasks)
        }
        log("board check: evidence from \(from) to \(to)")
        let evidence = try await boardEvidence(from: from, to: to)
        let prompt = boardCheckPrompt(tasks: tasks, evidence: evidence, person: person, from: from, to: to, language: language)
        let answer = try await ask(prompt, secret: secret, model: "sonnet", timeout: 600, assistant: assistant)
        guard let proposals = boardCheckProposals(answer, open: tasks) else {
            throw ProcessingError.failed("The board check", "the answer can't be read")
        }
        return (proposals, tasks)
    }
}
