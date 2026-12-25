import EngineCore
import Foundation

// A one-shot, local command. The UI supplies the selected file's contents on stdin.
// Only structured results go to stdout. Never log the transcript or open a default folder.
guard CommandLine.arguments.dropFirst() == ["transcript"] else { exit(2) }
let input = FileHandle.standardInput.readDataToEndOfFile()
guard input.count <= 8 * 1024 * 1024, let markdown = String(data: input, encoding: .utf8) else { exit(3) }
let lines = LiveCall.transcriptLines(markdown.replacingOccurrences(of: "\r\n", with: "\n"))
guard lines.allSatisfy({ $0.time.isFinite && $0.time < Double(Int32.max) }) else { exit(3) }
FileHandle.standardOutput.write(try JSONEncoder().encode(lines))
