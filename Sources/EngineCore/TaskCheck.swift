import Foundation

/// Claude's look at a task written in a hurry, before it goes on the board: the task completed with what can be
/// deduced (who, project from the map, date), and the questions about what cannot, each with a proposal.
public struct TaskCheck: Equatable, Sendable {
    public struct Question: Equatable, Sendable, Identifiable {
        public var id: String { question }
        public var question: String
        public var proposal: String

        public init(question: String, proposal: String) {
            self.question = question
            self.proposal = proposal
        }
    }

    public var complete: Bool
    /// The task as it would be accepting every proposal
    public var task: BoardTask
    public var questions: [Question]

    public init(complete: Bool, task: BoardTask, questions: [Question]) {
        self.complete = complete
        self.task = task
        self.questions = questions
    }

    /// What the user already chose in the panel ("for", "project", "when"): Claude does not ask about it again.
    public struct Decided: Sendable {
        public var person: String?
        public var project: String?
        public var due: String?

        public init(person: String? = nil, project: String? = nil, due: String? = nil) {
            self.person = person
            self.project = project
            self.due = due
        }
    }

    /// The request for `claude -p` (a fast model is enough: about 12 seconds measured on 30/10). The task and the
    /// questions come back in `language`, the language of the notes and of the board.
    public static func prompt(
        text: String, recorder: String, today: Date, decided: Decided, map: ProjectMap?, people: [String],
        language: NoteLanguage = .english
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE d MMMM yyyy (yyyy-MM-dd)"
        let projects = (map?.projects ?? []).filter { !$0.tag.isEmpty }.map { project in
            "- \(project.tag): \(project.name)"
                + (project.people.isEmpty ? "" : "; people: \(project.people.joined(separator: ", "))")
                + (project.words.isEmpty ? "" : "; keywords: \(project.words.joined(separator: ", "))")
        }
        var chosen: [String] = []
        if let person = decided.person { chosen.append("for whom: \(person)") }
        if let project = decided.project { chosen.append("project: \(project)") }
        if let due = decided.due { chosen.append("by: \(due)") }
        return """
            Today is \(formatter.string(from: today)). \(recorder) jotted down a task for their board: «\(text)».
            \(chosen.isEmpty ? "" : "Already chosen: \(chosen.joined(separator: ", ")). Ask nothing about it.\n")\
            Projects (tag: name; people; keywords that give them away):
            \(projects.isEmpty ? "- none" : projects.joined(separator: "\n"))
            Other known people: \(people.joined(separator: ", "))

            A task is complete when it has: a concrete action that makes clear when it is done; whom it is for (usually \
            \(recorder); another person if they have to do it, "Piero has to send me…"); the project, if it is work; \
            by when. Work out all you can (the person from the text, full name and project from the map, the date from \
            "by Friday", "tomorrow"). Ask at most 3 short questions, only about what cannot be worked out, each with a \
            concrete proposal. If the task is already clear, no questions. In the task field put the task as it would be \
            accepting all your proposals: title, person, project and date filled in, so that confirming is enough.
            Write the title, the questions and the proposals in \(language.name).
            Answer ONLY with this JSON:
            {"complete": true/false, "task": {"title": "<the action, short, as it would be accepting your \
            proposals>", "person": "<First Last>", "project": "<tag or null>", "due": "<YYYY-MM-DD or null>"}, \
            "questions": [{"question": "<question>", "proposal": "<proposal>"}]}
            """
    }

    /// Reads Claude's answer: the JSON, also inside a ```json block or with words around it.
    public static func parse(_ answer: String, recorder: String) -> TaskCheck? {
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"),
              let json = try? JSONSerialization.jsonObject(with: Data(answer[start...end].utf8)) as? [String: Any],
              let fields = json["task"] as? [String: Any]
        else { return nil }
        let text = { (key: String) -> String? in
            guard let value = fields[key] as? String else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || trimmed == "null" ? nil : trimmed
        }
        guard let title = text("title") else { return nil }
        let due = text("due").flatMap { value in
            value.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression).map { String(value[$0]) }
        }
        let questions = (json["questions"] as? [[String: Any]] ?? []).compactMap { item -> Question? in
            guard let question = item["question"] as? String, !question.isEmpty else { return nil }
            return Question(question: question, proposal: item["proposal"] as? String ?? "")
        }
        let task = BoardTask(
            title: title.prefix(1).uppercased() + title.dropFirst(), assignees: [text("person") ?? recorder],
            labels: text("project").map { [$0] } ?? [], due: due)
        return TaskCheck(complete: (json["complete"] as? Bool ?? false) && questions.isEmpty, task: task, questions: questions)
    }
}
