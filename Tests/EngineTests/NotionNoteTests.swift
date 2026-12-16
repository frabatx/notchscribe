import EngineCore
import Foundation
import Testing

@Suite struct NotionNoteTests {
    @Test func theDraftAsNotionsMarkdown() {
        let draft = """
            ---
            tags: [riunione, architettura]
            project: Alfa
            ---

            # Call Alfa

            ## Riassunto

            Come nella [[2026-11-10 - Prima|call di lunedì]]. Lo schema: ![[Alfa schema.jpg|400]] e poi altro.

            - punto
              - sotto-punto
                - ancora sotto

            ![[Alfa tabella.png]]

            ```
            ![[non toccare.jpg]]
            ```
            """
        let text = notionNoteText(draft)
        #expect(text.tags == ["riunione", "architettura"])
        #expect(text.images == ["Alfa schema.jpg", "Alfa tabella.png"])
        // The summary's first words in the callout; the picture, the rest and the list after it
        #expect(text.markdown == """
            ## Riassunto

            <callout icon="📝" color="gray_bg">
            Come nella call di lunedì. Lo schema:
            </callout>

            NOTCHSCRIBE_IMMAGINE_1

            e poi altro.

            - punto
            \t- sotto-punto
            \t\t- ancora sotto

            NOTCHSCRIBE_IMMAGINE_2

            ```
            ![[non toccare.jpg]]
            ```

            """)
    }

    @Test func summaryInACalloutAndLongPartsClosed() {
        let text = notionNoteText("""
            # Call

            ## Riassunto

            Si parte lunedì.

            Budget confermato.

            ## Posizioni

            - **Giulia**: per partire subito

            ## Marked moments ⭐

            ![[schermo.jpg]]

            ## Conclusioni

            Deciso.
            """)
        #expect(text.markdown == """
            ## Riassunto

            <callout icon="📝" color="gray_bg">
            Si parte lunedì.

            Budget confermato.
            </callout>

            <toggle heading="h2">
            Posizioni

            - **Giulia**: per partire subito
            </toggle>

            ## Marked moments ⭐

            NOTCHSCRIBE_IMMAGINE_1

            ## Conclusioni

            Deciso.

            """)
    }

    @Test func tagsWrittenOnePerLine() {
        #expect(notionNoteText("---\ntags:\n  - riunione\n  - \"budget\"\n---\n\n# T\n\nTesto.\n").tags == ["riunione", "budget"])
        #expect(notionNoteText("Testo senza proprietà.\n").markdown == "Testo senza proprietà.\n")
    }

    @Test func theTranscriptWithTheSpeakerOnItsOwnLine() {
        let engine = """
            # Call

            **Duration:** 12m 3s
            **Speakers (2):** Giulia Bianchi, Elio Rossi
            **Speaker Mapping:** tecnico

            ## Marked moments ⭐

            - 00:03 decisione

            ## Transcript

            **Giulia Bianchi** [00:01 → 00:05]
            : Ciao.

            **Elio Rossi** [00:06 → 00:09]
            : Buongiorno a tutti.

            ## Frame

            frame_001.jpg
            """
        #expect(notionTranscriptText(engine) == """
            Automatic transcript of the call, made on the Mac by notchscribe.

            **Duration:** 12m 3s\\
            **Speakers (2):** Giulia Bianchi, Elio Rossi

            ## Marked moments ⭐

            - 00:03 decisione

            ## Transcript

            **Giulia Bianchi** [00:01 → 00:05]\\
            Ciao.

            **Elio Rossi** [00:06 → 00:09]\\
            Buongiorno a tutti.

            """)
    }

    @Test func longTextsInPiecesBetweenParagraphs() {
        let paragraphs = (1...10).map { "Paragrafo \($0) " + String(repeating: "x", count: 20) }
        let chunks = notionChunks(paragraphs.joined(separator: "\n\n"), limit: 100)
        #expect(chunks.count == 4)
        #expect(chunks.allSatisfy { $0.count <= 100 })
        #expect(chunks.joined(separator: "\n\n") == paragraphs.joined(separator: "\n\n"))
    }

    @Test func datesWithTheOffsetOfThatDay() {
        let rome = TimeZone(identifier: "Europe/Rome")!
        #expect(notionDate(day: "2026-11-24", time: "10:05", timeZone: rome) == "2026-11-24T10:05:00+01:00")
        #expect(notionDate(day: "2026-07-01", time: "09:00", timeZone: rome) == "2026-07-01T09:00:00+02:00")
        #expect(notionDate(day: "2026-11-24", time: nil, timeZone: rome) == "2026-11-24")
    }

    @Test func theFactsGoInThePropertiesThatFit() throws {
        let json: [String: Any] = ["properties": [
            "Nome": ["type": "title", "title": [:]],
            "Data": ["type": "date", "date": [:]],
            "progetto": ["type": "select", "select": ["options": [["name": "Alfa"], ["name": "Beta"]]]],
            "Persone": ["type": "multi_select", "multi_select": ["options": []]],
            "Minuti": ["type": "rich_text", "rich_text": [:]],
            "Tags": ["type": "multi_select", "multi_select": ["options": []]],
        ]]
        let schema = try #require(NotionSchema(json: json))
        #expect(schema.title == "Nome")
        #expect(schema.projects == ["Alfa", "Beta"])
        // "Minuti" is there but as text: a number does not go there, and it is not added again under another name
        #expect(schema.missing == ["Client", "Meeting", "Recording"])
        #expect(Set((schema.missingProperties as? [String: [String: Any]] ?? [:]).keys) == ["Client", "Meeting", "Recording"])

        let facts = CallFacts(
            date: "2026-11-24", time: "10:05", minutes: 30, project: "Alfa", client: "Cliente, srl",
            people: ["Giulia Bianchi", "Elio Rossi"], meeting: "Allineamento")
        let page = schema.page(title: "2026-11-24 - Call", facts: facts, tags: ["riunione"], timeZone: TimeZone(identifier: "Europe/Rome")!)
        #expect(Set(page.keys) == ["Nome", "Data", "progetto", "Persone", "Tags"])
        #expect((page["Data"] as? [String: [String: String]])?["date"]?["start"] == "2026-11-24T10:05:00+01:00")
        #expect((page["progetto"] as? [String: [String: String]])?["select"]?["name"] == "Alfa")
        #expect((page["Persone"] as? [String: [[String: String]]])?["multi_select"]?.map { $0["name"] } == ["Giulia Bianchi", "Elio Rossi"])
        let title = (page["Nome"] as? [String: [[String: Any]]])?["title"]?.first?["text"] as? [String: String]
        #expect(title?["content"] == "2026-11-24 - Call")
    }
}
