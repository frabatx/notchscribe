import EngineCore
import ApplicationCore
import Foundation

// One request on stdin. Only structured results go to stdout.
guard CommandLine.arguments.count == 2, ["transcript", "board", "windows", "speaker", "settings", "meetings", "check-meetings"].contains(CommandLine.arguments[1]) else { exit(2) }
let input = FileHandle.standardInput.readDataToEndOfFile()
guard input.count <= 8 * 1024 * 1024 else { exit(3) }
if CommandLine.arguments[1] == "check-meetings" {
    FileHandle.standardOutput.write(await MeetingCheckCommand.run(input))
    exit(0)
}
if CommandLine.arguments[1] == "meetings" {
    guard let output = try? MeetingSearch.response(input, settings: DesktopConfiguration.load().shared) else { exit(3) }
    FileHandle.standardOutput.write(output)
    exit(0)
}
if CommandLine.arguments[1] == "settings" {
    let output = await SettingsCommand.run(input)
    FileHandle.standardOutput.write(output)
    exit(0)
}
if CommandLine.arguments[1] == "speaker" {
    guard let output = try? WindowsScreen.response(input) else { exit(3) }
    FileHandle.standardOutput.write(output)
    exit(0)
}
if CommandLine.arguments[1] == "windows" {
    guard let output = try? await WindowsReview.response(input) else { exit(3) }
    FileHandle.standardOutput.write(output)
    exit(0)
}
if CommandLine.arguments[1] == "board" {
    let board = DesktopBoard(settings: DesktopConfiguration.load().shared)
    guard let output = try? board.response(input) else { exit(3) }
    FileHandle.standardOutput.write(output)
    exit(0)
}
guard let markdown = String(data: input, encoding: .utf8) else { exit(3) }
let lines = LiveCall.transcriptLines(markdown.replacingOccurrences(of: "\r\n", with: "\n"))
guard lines.allSatisfy({ $0.time.isFinite && $0.time < Double(Int32.max) }) else { exit(3) }
FileHandle.standardOutput.write(try JSONEncoder().encode(lines))
