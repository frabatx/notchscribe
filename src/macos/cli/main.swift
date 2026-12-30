import ApplicationCore
import EngineCore
import EngineMac
import Foundation
import MacSpeech

let usage = """
    notchscribe-engine — transcribes a recording on this Mac and writes transcript.md

    usage: notchscribe-engine <recording | package-folder> [options]
           notchscribe-engine voices [--forget NAME | --rename NAME --to NAME | --learn RECORDING --from TRANSCRIPT]

      <recording>          a video or an audio file (mov, mp4, m4a, wav, mkv)
      <package-folder>     a folder recorded by the notchscribe app (with meeting.json)

      -o, --output DIR     base output folder (default: the recording's folder)
      --start T            start (MM:SS, HH:MM:SS or seconds)
      --stop T             end
      --speakers N         exact number of voices, if you know it
      --me NAME            your name, for the recorder's voice (default: $NOTCHSCRIBE_ME, or "Me"; "Io" with
                           the notes in Italian)
      --interval S         seconds between two analysed frames (default 2)
      --no-video           skips screenshots, OCR and the names from Teams or Meet
      --voices             uses the voice library: names the voices the screen leaves anonymous
                           and learns the ones named for sure (for packages the preset decides too)
      --force              overwrites a transcript.md already there

      voices               lists the people in the voice library (~/Library/Application Support/notchscribe/voci.json)
      voices --forget N    removes person N's voice from the library
      tasks [--all] [--mine] [--for NAME] [--project P] [--status "To Do,In Progress"] [--json]
                           the task board (the folder set in the app; by default ~/Tasks), Backlog.md format,
                           column by column;
                           --json: the open tasks (with --all the done ones too) with description, dates (local time)
                           and source notes
      tasks --add TITLE [--for NAME] [--project P] [--due YYYY-MM-DD] [--priority high|medium|low]
            [--status COLUMN] [--note PATH] [--description TEXT]
      tasks --move TASK-3 COLUMN     (To Do, In Progress, Waiting, Done)
      tasks --move TASK-3 --due YYYY-MM-DD
                           same column, new due date (to put off a stuck task)
      tasks --done TASK-3 [--reason TEXT] [--note PATH]
                           to Done; the reason goes at the end of the description ("Closed on 21/11/2026: …"),
                           the note (the call where it was settled) among the references
      tasks --import-todo NOTE [--for NAME]
                           brings onto the board the open tasks of a note in the Tasks format (- [ ] … 📅 … #tag)
      convert --from obsidian|folder|notion --to obsidian|folder|notion [--source F] [--destination F] [--dry-run]
              [--max N] [--only TITLE|PAGE]
                           brings the calls (note, transcript, pictures) from one place to another, always as a copy;
                           the ones already brought are skipped. For Notion: NOTCHSCRIBE_NOTION_TOKEN, or the app
                           (Settings › Notes)
      meetings             search local meeting notes using JSON on stdin (see the meetings skill)
      settings [--json]
                           who records and where recordings, notes, pictures and tasks are, as the app set them
      note FOLDER --note NOTE [--date YYYY-MM-DDTHH:MM] [--no-properties] [--vault V]
                           for a note written by hand from a recording already transcribed: the transcript in the vault
                           (<project folder>/00_Transcriptions) and, in the note, the link and the call's properties
                           (date with the time, minutes, project, client, participants, meeting), as the app does;
                           --date when the folder is not named "YYYY-MM-DD HH-MM-SS"; --no-properties for a note
                           that is not the call's (an updated proposal): only the link to the transcript.
                           With the notes in a plain Markdown folder the links are relative, not [[…]]
      mcp                  MCP server for Claude (Code, app) and Codex: the call being recorded now, or the last one.
                           Tools: current_call, who_is_speaking, transcript, search, screen, add_point. Claude starts
                           it by itself (claude mcp add notchscribe -- notchscribe-engine mcp)
      context [--title T] [--people "A, B"] [--briefing]
                           the call now (the Teams window) or the one titled T: project, notes to look at and,
                           with --briefing, a few lines by Claude to be up to speed
      voices --name FOLDER --voice M1 --as NAME
                           names an unnamed voice of a recording of the app, and learns it
      voices --rename N --to M
                           renames N to M (or merges N into M, if M is already there); from then on M even if the
                           screen shows N
      voices --learn R --from T
                           learns the voices of recording R (video, audio or package) with the names
                           of transcript T, checked by hand
      voices --collect [FOLDER]
                           keeps the prints of the unnamed voices of the recordings already made (with the voice
                           library on), for the app to group them; FOLDER defaults to ~/Movies
    """

// The Italian commands and options of before are read as the English ones (EngineArguments.swift in EngineCore)
let engineArguments = englishArguments(Array(CommandLine.arguments.dropFirst()))

func parseOptions(_ args: [String]) -> TranscriptionRequest? {
    var positional: [String] = []
    var output: String?
    var options = TranscriptionRequest(media: URL(fileURLWithPath: "."))
    var index = 0
    func next() -> String? {
        index += 1
        return index < args.count ? args[index] : nil
    }
    while index < args.count {
        switch args[index] {
        case "-o", "--output": output = next()
        case "--start": options.start = next().flatMap(parseTime)
        case "--stop": options.stop = next().flatMap(parseTime)
        case "--speakers": options.speakers = next().flatMap { Int($0) }
        case "--me": options.me = next() ?? options.me
        case "--interval": options.interval = next().flatMap { Double($0) } ?? options.interval
        case "--no-video": options.video = false
        case "--voices": options.voices = true
        case "--force": options.force = true
        case "-h", "--help": return nil
        default: positional.append(args[index])
        }
        index += 1
    }
    guard positional.count == 1 else { return nil }
    options.media = URL(fileURLWithPath: positional[0]).standardizedFileURL
    options.outputBase = output.map { URL(fileURLWithPath: $0) } ?? options.media.deletingLastPathComponent()
    return options
}

func peakMemoryMB() -> Int {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Int(usage.ru_maxrss / 1_048_576)
}

/// `notchscribe-engine mcp`: the MCP server on standard input and output, a JSON message per line. Nothing else may
/// go to standard output: it is the channel to Claude.
func runMcpServer() -> Never {
    let settings = SharedSettings.load()
    let server = LiveCallServer(recordings: settings.recordings, vault: settings.notes, screenJPEG: { jpegForAssistant($0) })
    while let line = readLine(strippingNewline: true) {
        guard let data = line.data(using: .utf8), !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
        let reply: [String: Any]?
        if let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            reply = server.handle(message)
        } else {
            reply = ["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Invalid JSON"]]
        }
        if let reply, var out = try? JSONSerialization.data(withJSONObject: reply) {
            out.append(0x0A)
            FileHandle.standardOutput.write(out)
        }
    }
    exit(0)
}

let pipeline = TranscriptionPipeline(
    inputs: MacMedia(), speech: FluidSpeech(), storage: MacVoiceStorage(), peakMemoryMB: peakMemoryMB,
    output: { text in
        print(text, terminator: "")
        fflush(stdout)
    })
let command = engineArguments.first
let rest = Array(engineArguments.dropFirst())

if command == "mcp" {
    runMcpServer()
}

if command == "note" {
    do {
        try runNoteCommand(rest)
    } catch {
        print("Can't do it: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}

if command == "convert" {
    do {
        try await runConvertCommand(rest)
    } catch {
        print("Can't do it: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}

if command == "tasks" {
    do {
        try runTasksCommand(rest)
    } catch {
        print("Error: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}
if command == "meetings" {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard rest.isEmpty, let data = try? MeetingSearch.response(input, settings: .load()) else {
        FileHandle.standardError.write(Data("Check the query and local notes destination.\n".utf8))
        exit(3)
    }
    FileHandle.standardOutput.write(data)
    exit(0)
}
if command == "settings" {
    // For the skills: who records and where things are, as the app set them
    let settings = SharedSettings.load()
    if rest.contains("--json") {
        let data = (try? JSONSerialization.data(withJSONObject: settings.json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        print(String(decoding: data, as: UTF8.self))
    } else {
        print("""
            name: \(settings.name)
            recordings: \(settings.recordings.path)
            notes: \(settings.notes.path) (\(settings.destination.name))
            notes without a project: \(settings.notesWithoutProject) (inside the notes folder)
            images: \(settings.images) (inside the notes folder, a subfolder per project)
            tasks: \(settings.tasks.path)
            """)
    }
    exit(0)
}
if command == "context" {
    await runContextCommand(rest, processing: Processing(tools: MacTools(), log: { print($0) }))
    exit(0)
}
if command == "voices" {
    do {
        try await pipeline.processVoices(voiceRequest(rest))
    } catch let failure as CommandFailure {
        print(failure.localizedDescription)
        exit(1)
    } catch {
        print("\nError: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}
guard let options = parseOptions(engineArguments) else {
    print(usage)
    exit(2)
}
guard FileManager.default.fileExists(atPath: options.media.path) else {
    print("File not found: \(options.media.path)")
    exit(1)
}

do {
    try await pipeline.transcribe(options)
} catch let failure as CommandFailure {
    print(failure.localizedDescription)
    exit(1)
} catch {
    print("\nError: \(error.localizedDescription)")
    exit(1)
}
