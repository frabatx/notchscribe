import Foundation

/// The Italian names the engine's commands and options had before 2026-12: hooks, skills and apps on other Macs may
/// still use them, so `englishArguments` reads them as their English twins.
public let italianCommands = [
    "voci": "voices", "compiti": "tasks", "converti": "convert", "impostazioni": "settings", "nota": "note",
    "contesto": "context",
]
public let italianOptions = [
    "--voci": "--voices", "--dimentica": "--forget", "--correggi": "--rename", "--in": "--to", "--impara": "--learn",
    "--da": "--from", "--a": "--to", "--nomina": "--name", "--voce": "--voice", "--come": "--as", "--raccogli": "--collect",
    "--tutti": "--all", "--miei": "--mine", "--per": "--for", "--progetto": "--project", "--stato": "--status",
    "--aggiungi": "--add", "--scadenza": "--due", "--priorita": "--priority", "--priorità": "--priority", "--nota": "--note",
    "--descrizione": "--description", "--sposta": "--move", "--fatto": "--done", "--motivo": "--reason",
    "--importa-todo": "--import-todo", "--origine": "--source", "--destinazione": "--destination", "--prova": "--dry-run",
    "--solo": "--only", "--data": "--date", "--senza-proprieta": "--no-properties", "--senza-proprietà": "--no-properties",
    "--titolo": "--title", "--persone": "--people", "--registro": "--log",
]

/// The engine's options (English names) that take the argument after them as their value, in any command
public let engineValueOptions: Set<String> = [
    "-o", "--output", "--start", "--stop", "--speakers", "--me", "--interval",  // transcribing
    "--forget", "--rename", "--to", "--learn", "--from", "--name", "--voice", "--as", "--collect",  // voices
    "--add", "--for", "--project", "--status", "--due", "--priority", "--note", "--description", "--move", "--done",
    "--reason", "--import-todo",  // tasks
    "--source", "--destination", "--max", "--only", "--log",  // convert
    "--date", "--vault", "--title", "--people",  // note, context
]

/// The arguments with the Italian command and options turned into the English ones. Only what stands where an
/// option goes is turned: the value after an option that takes one stays as it is, so a task titled "--nota"
/// (`tasks --add --nota`) keeps its title.
public func englishArguments(_ args: [String]) -> [String] {
    var result: [String] = []
    var value = false
    for (index, arg) in args.enumerated() {
        if value {
            result.append(arg)
            value = false
            continue
        }
        let english = (index == 0 ? italianCommands[arg] : nil) ?? italianOptions[arg] ?? arg
        result.append(english)
        value = engineValueOptions.contains(english)
    }
    return result
}
