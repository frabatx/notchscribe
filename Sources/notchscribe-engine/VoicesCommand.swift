import ApplicationCore
import EngineCore
import Foundation

func voiceRequest(_ args: [String]) -> VoiceRequest {
    switch args.first {
    case "--collect":
        return .collect(args.count > 1 ? URL(fileURLWithPath: args[1]) : SharedSettings.load().recordings)
    case "--learn" where args.count == 4 && args[2] == "--from":
        return .learn(media: URL(fileURLWithPath: args[1]), transcript: URL(fileURLWithPath: args[3]))
    case "--name" where args.count >= 6:
        if let voice = args.firstIndex(of: "--voice"), voice + 1 < args.count, let name = args.firstIndex(of: "--as") {
            return .name(package: URL(fileURLWithPath: args[1]), label: args[voice + 1],
                         name: args[(name + 1)...].joined(separator: " "))
        }
    case "--rename":
        if let into = args.firstIndex(of: "--to") {
            return .rename(args[1..<into].joined(separator: " "), to: args[(into + 1)...].joined(separator: " "))
        }
    case "--forget":
        return .forget(args.dropFirst().joined(separator: " "))
    default: break
    }
    return .list
}
