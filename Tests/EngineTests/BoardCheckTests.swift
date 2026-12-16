import EngineCore
import Foundation
import Testing

@Suite struct BoardCheckTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: 2026, month: 12, day: day, hour: hour, minute: minute).date!
    }

    private func task(_ number: Int, _ title: String, status: String = "To Do", created: String = "2026-12-01 10:00",
                      people: [String] = ["Ferruccio Bellanti"]) -> BoardTask {
        BoardTask(id: "TASK-\(number)", title: title, status: status, assignees: people, labels: ["nova"], created: created)
    }

    @Test func itRunsOnceADayFromTheEveningAndCatchesUpADayMissed() {
        // Never before a starting point (see the next test)
        #expect(!BoardCheck.isDue(now: at(9, 10), lastRun: nil, hour: 19, calendar: calendar))
        // Checked yesterday evening: not again until this evening
        #expect(!BoardCheck.isDue(now: at(9, 10), lastRun: at(8, 19, 5), hour: 19, calendar: calendar))
        #expect(!BoardCheck.isDue(now: at(9, 18, 59), lastRun: at(8, 19, 5), hour: 19, calendar: calendar))
        #expect(BoardCheck.isDue(now: at(9, 19, 1), lastRun: at(8, 19, 5), hour: 19, calendar: calendar))
        #expect(!BoardCheck.isDue(now: at(9, 23), lastRun: at(9, 19, 2), hour: 19, calendar: calendar))
        // The Mac was off yesterday evening: the next morning
        #expect(BoardCheck.isDue(now: at(9, 8), lastRun: at(7, 19, 3), hour: 19, calendar: calendar))
    }

    @Test func theFirstCheckIsTheEveningAfterTheFirstLaunch() {
        var check = BoardCheck()
        let first = check.start(at: at(9, 10))
        let again = check.start(at: at(9, 11))
        #expect(first && !again && check.started == at(9, 10) && check.lastRun == nil)
        #expect(!BoardCheck.isDue(now: at(9, 10, 1), lastRun: check.startingPoint, hour: 19, calendar: calendar))
        #expect(BoardCheck.isDue(now: at(9, 19, 1), lastRun: check.startingPoint, hour: 19, calendar: calendar))
        // Launched after 19:00: tomorrow evening
        var late = BoardCheck()
        _ = late.start(at: at(9, 21))
        #expect(!BoardCheck.isDue(now: at(10, 18), lastRun: late.startingPoint, hour: 19, calendar: calendar))
        #expect(BoardCheck.isDue(now: at(10, 19, 5), lastRun: late.startingPoint, hour: 19, calendar: calendar))
        // A check that ran already is never "started" again
        var old = BoardCheck(lastRun: at(8, 19))
        let restarted = old.start(at: at(9, 10))
        #expect(!restarted && old.started == nil && old.startingPoint == at(8, 19))
    }

    @Test func aFailedCheckKeepsTheDaysToCheckAndIsTriedAgainLater() {
        var check = BoardCheck(lastRun: at(8, 19, 5))
        check.failed("Collecting the evidence failed: code 1", at: at(9, 19, 1))
        #expect(check.lastRun == at(8, 19, 5) && check.lastAttempt == at(9, 19, 1) && check.lastError != nil)
        // Not at every look, but a couple of hours later; it still looks from the last finished check
        #expect(!BoardCheck.isDue(now: at(9, 19, 30), lastRun: check.lastRun, lastAttempt: check.lastAttempt, hour: 19, calendar: calendar))
        #expect(BoardCheck.isDue(now: at(9, 21, 2), lastRun: check.lastRun, lastAttempt: check.lastAttempt, hour: 19, calendar: calendar))
        #expect(BoardCheck.since(now: at(9, 21, 2), lastRun: check.lastRun, calendar: calendar) == "2026-12-08 19:05")
        check.finished([], open: [], at: at(9, 21, 2))
        #expect(check.lastRun == at(9, 21, 2) && check.lastAttempt == nil && check.lastError == nil)
    }

    @Test func proposalsBelongToTheBoardTheyWereMadeFor() {
        let open = [task(1, "Mandare il piano a Lucio")]
        let one = BoardCheck.Proposal(id: "TASK-1", kind: "done", why: "mandato il 9/12", proof: "")
        var check = BoardCheck()
        check.finished([one], open: open, at: at(9, 19), board: "/boards/alfa")
        check.dismiss("TASK-7")
        #expect(check.isAbout(board: "/boards/alfa") && !check.isAbout(board: "/boards/beta"))
        // Another board folder: TASK-1 there is another task, so the proposals and the "no"s go
        check.use(board: "/boards/beta")
        #expect(check.proposals.isEmpty && check.dismissed.isEmpty && check.board == "/boards/beta")
        // A check saved before the folder was kept is taken as the board in use
        var older = BoardCheck(proposals: [one])
        #expect(older.isAbout(board: "/boards/alfa"))
        older.use(board: "/boards/alfa")
        #expect(older.proposals == [one] && older.board == "/boards/alfa")
    }

    @Test func itLooksFromTheMomentOfTheLastCheckAtMostAWeekBack() {
        #expect(BoardCheck.since(now: at(9, 19), lastRun: at(8, 19, 5), calendar: calendar) == "2026-12-08 19:05")
        // Days missed: all of them, but at most a week: exactly 7 × 24 hours, not from the start of that day
        #expect(BoardCheck.since(now: at(20, 19), lastRun: at(2, 19), calendar: calendar) == "2026-12-13 19:00")
        #expect(BoardCheck.since(now: at(20, 19), lastRun: at(13, 18, 59), calendar: calendar) == "2026-12-13 19:00")
        #expect(BoardCheck.since(now: at(20, 19), lastRun: at(13, 19, 1), calendar: calendar) == "2026-12-13 19:01")
        // The minute is cut, but never past the week: 19:00:30 a week ago is 19:01, not 19:00
        let late = at(20, 19).addingTimeInterval(30)
        #expect(BoardCheck.since(now: late, lastRun: at(2, 19), calendar: calendar) == "2026-12-13 19:01")
        #expect(BoardCheck.since(now: late, lastRun: at(14, 9).addingTimeInterval(40), calendar: calendar) == "2026-12-14 09:00")
        // No starting point (a "Check now" before any was recorded): from now, nothing from before the first launch
        #expect(BoardCheck.since(now: at(9, 19), lastRun: nil, calendar: calendar) == "2026-12-09 19:00")
        // The first check after the first launch (the 8th at 21:00): nothing from before the installation
        var check = BoardCheck()
        _ = check.start(at: at(8, 21))
        #expect(BoardCheck.since(now: at(9, 19), lastRun: check.startingPoint, calendar: calendar) == "2026-12-08 21:00")
    }

    @Test func thePromptListsTheOpenTasksNewestFirst() {
        let tasks = [
            task(3, "Mandare il piano a Lucio", created: "2026-11-20 10:00"),
            task(8, "Rivedere le stime", status: "Waiting", created: "2026-11-25 16:00", people: ["Lucio Cavallin"]),
            task(5, "Chiudere il contratto", status: "Done"),
        ]
        let prompt = boardCheckPrompt(tasks: tasks, evidence: "# Prove dal 2026-12-08 al 2026-12-09", person: "Ferruccio Bellanti",
                                      from: "2026-12-08", to: "2026-12-09")
        #expect(prompt.contains("Evening check of Ferruccio Bellanti's task board"))
        #expect(prompt.contains("from 2026-12-08 to 2026-12-09") && prompt.contains("in English"))
        let first = prompt.range(of: "- TASK-8 · Rivedere le stime · for Lucio Cavallin · project nova · since 2026-11-25 · Waiting")
        let second = prompt.range(of: "- TASK-3 · Mandare il piano a Lucio")
        #expect(first != nil && second != nil && first!.lowerBound < second!.lowerBound)
        #expect(!prompt.contains("TASK-5"))
        #expect(prompt.hasSuffix("# Prove dal 2026-12-08 al 2026-12-09"))
    }

    @Test func theAnswerGivesOnlyOpenTasksOnceEach() {
        let tasks = [task(3, "Mandare il piano a Lucio"), task(5, "Chiudere il contratto", status: "Done"), task(7, "Schema degli ambienti")]
        let answer = """
            Ecco il risultato:
            ```json
            {"closes": [
              {"id": "TASK-3", "kind": "fatto", "why": "piano mandato a Lucio il 9/12 (sessione del 9/12)", "proof": "sessione: «mandato il piano»"},
              {"id": "task-7", "kind": "Superato", "why": "deciso di non farlo nella call del 9/12", "proof": ""},
              {"id": "TASK-3", "kind": "fatto", "why": "di nuovo"},
              {"id": "TASK-5", "kind": "fatto", "why": "già chiuso"},
              {"id": "TASK-99", "kind": "fatto", "why": "non esiste"},
              {"id": "TASK-7", "kind": "fatto", "why": "doppio"},
              {"id": "TASK-8", "kind": "boh", "why": ""}
            ]}
            ```
            """
        let proposals = boardCheckProposals(answer, open: tasks)
        #expect(proposals?.map(\.id) == ["TASK-3", "TASK-7"])
        #expect(proposals?.last?.kind == "superseded")  // the Italian kinds of an older answer are read too
        #expect(proposals?.first?.why == "piano mandato a Lucio il 9/12 (sessione del 9/12)")
        #expect(boardCheckProposals(#"{"closes": []}"#, open: tasks) == [])
        #expect(boardCheckProposals("Non ho trovato niente.", open: tasks) == nil)
    }

    @Test func proposalsWaitUntilTickedOrRefusedAndARefusalIsForever() throws {
        let open = [task(3, "Mandare il piano a Lucio"), task(7, "Schema degli ambienti"), task(9, "Rivedere le stime")]
        let three = BoardCheck.Proposal(id: "TASK-3", kind: "fatto", why: "mandato il 9/12", proof: "")
        let seven = BoardCheck.Proposal(id: "TASK-7", kind: "superato", why: "non serve più", proof: "")
        var check = BoardCheck()
        check.finished([three, seven], open: open, at: at(9, 19))
        #expect(check.proposals.map(\.id) == ["TASK-3", "TASK-7"] && check.lastRun == at(9, 19))
        check.dismiss("TASK-7")
        check.closed("TASK-3")
        #expect(check.proposals.isEmpty && check.dismissed == ["TASK-7"])
        // The next evening: TASK-7 is not proposed again, TASK-9 is new
        let nine = BoardCheck.Proposal(id: "TASK-9", kind: "doppione", why: "doppione di TASK-7", proof: "")
        check.finished([seven, nine], open: open, at: at(10, 19))
        #expect(check.proposals.map(\.id) == ["TASK-9"])
        // TASK-9 closed by hand meanwhile: it drops out
        var done = open
        done[2].status = "Done"
        #expect(check.pending(done).isEmpty && check.pending(open).map(\.task.id) == ["TASK-9"])
        // Kept on disk between launches
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("controllo-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try check.save(to: file)
        #expect(BoardCheck.load(from: file) == check)
        #expect(BoardCheck.load(from: file.appendingPathExtension("manca")) == BoardCheck())
    }
}
