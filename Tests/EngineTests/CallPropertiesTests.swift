import EngineCore
import Foundation
import Testing

@Suite struct CallPropertiesTests {
    private func map() -> ProjectMap {
        var reg = ProjectMap.Project(name: "Compliance Coach")
        reg.client = "ACME"
        reg.words = ["CompCoach"]
        reg.vaultFolders = ["04 - Work/Acme/07 - Compliance coach"]
        var nova = ProjectMap.Project(name: "NOVA")
        nova.client = "NOVA (cliente di prova, con Lucio)"
        nova.vaultFolders = ["04 - Work/03 - NOVA"]
        return ProjectMap(projects: [reg, nova])
    }

    @Test func lengthsInEveryWayTheyAreWritten() {
        #expect(minutes(fromDuration: " 18m 51s  ") == 19)
        #expect(minutes(fromDuration: "1h 2m 3s") == 62)
        #expect(minutes(fromDuration: "~01:13:51") == 74)
        #expect(minutes(fromDuration: "2:46") == 3)
        #expect(minutes(fromDuration: "45 min") == 45)
        #expect(minutes(fromDuration: "20s") == 1)
        #expect(minutes(fromDuration: "non so") == nil)
    }

    @Test func factsOfARecordedCall() {
        let engine = """
            # Call Teams 2026-11-09 11-23-22

            **Durata:** 18m 51s
            **Hanno parlato (4):** Ferruccio Bellanti, Piero Galassi Righi, Voce 2, ?
            """
        let facts = callFacts(
            transcript: engine, folderName: "2026-11-09 11-23-22",
            notePath: "04 - Work/Acme/07 - Compliance coach/2026-11-09 - CompCoach.md",
            windowTitles: ["Chat | Condor group | Contoso", "[INT] ACME | Allineamento | Contoso | x@example.com", "Teams NRC"], map: map())
        #expect(facts == CallFacts(
            date: "2026-11-09", time: "11:23", minutes: 19, project: "Compliance Coach", client: "ACME",
            people: ["Ferruccio Bellanti", "Piero Galassi Righi"], meeting: "[INT] ACME | Allineamento"))
        #expect(callProperties(facts).first! == ("date", .raw("2026-11-09T11:23")))
        #expect(!callProperties(facts).contains { $0.key == "ora" })
        #expect(callProperties(CallFacts(date: "2026-09-23")).first! == ("date", .raw("2026-09-23")))
        #expect(fullMeetingTitle("Stand-up", windowTitles: ["Stand-up | Microsoft Teams"]) == "Stand-up")
        // A folder named by hand, a note outside the projects, no transcript: only the day
        #expect(callFacts(transcript: "", folderName: "2026-09-23 Condor approach", notePath: "Inbox/N.md", windowTitles: [], map: map())
            == CallFacts(date: "2026-09-23"))
        #expect(callFacts(transcript: "", folderName: "2026-10-08 14-40-21", notePath: "04 - Work/03 - NOVA/05 - Call/N.md",
                          windowTitles: [], map: map()).client == "NOVA")
    }

    @Test func textsAreQuotedOnlyWhenTheyNeedIt() {
        #expect(yamlText("Compliance Coach") == "Compliance Coach")
        #expect(yamlText("Noè Castellan") == "Noè Castellan")
        #expect(yamlText("11:23") == "\"11:23\"")
        #expect(yamlText("[[Nota]]") == "\"[[Nota]]\"")
        #expect(yamlText("2026-11-09") == "\"2026-11-09\"")
        #expect(yamlText("Fornaci / Condor Industries") == "Fornaci / Condor Industries")
        #expect(yamlText("Piero \"il capo\" #1") == "\"Piero \\\"il capo\\\" #1\"")
    }

    @Test func propertiesReplaceTheirOwnAndKeepTheOthers() {
        let note = """
            ---
            tags: [riunione, acme]
            data: 2026-11-09
            progetto: Altro
            partecipanti:
              - Vecchio
            stato: bozza-da-approvare
            ---

            # Nota
            ---
            testo
            """
        let result = settingProperties(note, [
            ("progetto", .text("Compliance Coach")), ("partecipanti", .list(["Piero Galassi Righi"])),
            ("minuti", .raw("19")), ("stato", .text("approvata")),
        ])
        #expect(result == """
            ---
            tags: [riunione, acme]
            data: 2026-11-09
            progetto: Compliance Coach
            partecipanti:
              - Piero Galassi Righi
            stato: approvata
            minuti: 19
            ---

            # Nota
            ---
            testo
            """)
        #expect(settingProperties("# Nota\n", [("data", .raw("2026-11-09"))]) == "---\ndata: 2026-11-09\n---\n\n# Nota\n")
        #expect(settingProperties("---\n---\n# Nota", [("data", .raw("2026-11-09"))]) == "---\ndata: 2026-11-09\n---\n# Nota")
    }
}
