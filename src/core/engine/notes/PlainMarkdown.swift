import Foundation

/// A note in Obsidian's style turned into the Markdown any editor reads (Typora, VS Code, iA Writer, GitHub):
/// `[[Nota]]` becomes `[Nota](<../Cartella/Nota.md>)`, `![[foto.jpg]]` becomes `![foto](<allegati/foto.jpg>)`, with
/// paths relative to the note (`file`, its path inside the notes folder). `resolve` gives where a name points
/// (`"Nota"`, `"Nota.md"`, `"foto.jpg"`, `"Cartella/Nota"`), inside the notes folder; a link it does not know
/// becomes plain text, a picture it does not know keeps its name. In the properties a link becomes the relative
/// path as text. Code (fenced or inline) stays as it is.
public func plainMarkdown(_ markdown: String, at file: String, keepUnknown: Bool = false, resolve: (String) -> String?) -> String {
    let wikilink = try! NSRegularExpression(pattern: #"(!?)\[\[([^\]\|#\n]*)(#[^\]\|\n]*)?(\|[^\]\n]*)?\]\]"#)
    let folder = (file as NSString).deletingLastPathComponent

    func convert(_ text: String, inProperties: Bool) -> String {
        var result = ""
        var last = text.startIndex
        for match in wikilink.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text) else { continue }
            let part = { (i: Int) in Range(match.range(at: i), in: text).map { String(text[$0]) } }
            let embed = part(1) == "!"
            let name = (part(2) ?? "").trimmingCharacters(in: .whitespaces)
            let heading = part(3).map { String($0.dropFirst()).trimmingCharacters(in: .whitespaces) }
            let alias = part(4).map { String($0.dropFirst()).trimmingCharacters(in: .whitespaces) }
            result += text[last..<whole.lowerBound]
            last = whole.upperBound
            let target = name.isEmpty ? nil : resolve(name)
            // A note that is not there (the converter brings only the calls): its link stays as written
            if keepUnknown && target == nil && !(embed && isImageName(name)) {
                result += text[whole]
                continue
            }
            let shown = (name as NSString).lastPathComponent
            let title = shown.lowercased().hasSuffix(".md") ? String(shown.dropLast(3)) : shown
            if inProperties {
                result += target.map { relativeLink(from: folder, to: $0) } ?? title
                continue
            }
            let isPicture = isImageName(name)
            // "![[foto.jpg|300]]": the number is a size, not a caption
            // In a picture's embed a bare number is its width, not a caption
            let caption = alias.flatMap { embed && $0.range(of: #"^\d+(x\d+)?$"#, options: .regularExpression) != nil ? nil : $0 }
            if embed && isPicture {
                let path = target.map { relativeLink(from: folder, to: $0) } ?? name
                result += "![\(caption ?? (title as NSString).deletingPathExtension)](\(linkDestination(path)))"
            } else if let target {
                let anchor = heading.map { "#" + headingAnchor($0) } ?? ""
                let text = caption ?? (heading.map { "\(title) › \($0)" } ?? title)
                result += "[\(text)](\(linkDestination(relativeLink(from: folder, to: target) + anchor)))"
            } else {
                result += caption ?? (name.isEmpty ? heading ?? "" : title)
            }
        }
        result += text[last...]
        return result
    }

    var lines = markdown.components(separatedBy: "\n")
    var inProperties = lines.first == "---"
    var fence: String?
    for index in lines.indices {
        let line = lines[index]
        if index > 0, inProperties, line.trimmingCharacters(in: .whitespaces) == "---" {
            inProperties = false
            continue
        }
        if inProperties {
            lines[index] = convert(line, inProperties: true)
            continue
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if let open = fence {
            if trimmed.hasPrefix(open) { fence = nil }
            continue
        }
        if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
            fence = String(trimmed.prefix(3))
            continue
        }
        guard line.contains("[[") else { continue }
        // Outside the inline code only: the pieces between backticks stay as they are
        lines[index] = line.components(separatedBy: "`").enumerated()
            .map { $0.offset.isMultiple(of: 2) ? convert($0.element, inProperties: false) : $0.element }
            .joined(separator: "`")
    }
    return lines.joined(separator: "\n")
}

/// From a folder to a file, both inside the notes folder: "../00_Transcriptions/Nota (trascrizione).md".
public func relativeLink(from folder: String, to target: String) -> String {
    let from = folder.split(separator: "/").map(String.init)
    let to = target.split(separator: "/").map(String.init)
    var common = 0
    while common < from.count, common < to.count - 1, from[common] == to[common] { common += 1 }
    return (Array(repeating: "..", count: from.count - common) + to[common...]).joined(separator: "/")
}

/// A path as a link's destination: in angle brackets when it has spaces or parentheses, as CommonMark wants.
public func linkDestination(_ path: String) -> String {
    path.rangeOfCharacter(from: CharacterSet(charactersIn: " ()")) == nil ? path : "<\(path)>"
}

/// A heading as the anchor most previews give it: "Punti aperti (2)" → "punti-aperti-2".
public func headingAnchor(_ heading: String) -> String {
    heading.lowercased().unicodeScalars
        .compactMap { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? Character($0) : $0 == " " ? "-" : nil }
        .map(String.init).joined()
}

private func isImageName(_ name: String) -> Bool {
    ["jpg", "jpeg", "png", "gif", "webp", "heic", "svg", "bmp", "tif", "tiff"]
        .contains((name as NSString).pathExtension.lowercased())
}

/// The notes and pictures of a notes folder by name, as Obsidian finds them: what a `[[…]]` points to when the note
/// is written as plain Markdown. Files added with `add` win over the ones found on disk; among those, the shortest path.
public struct NoteNames: Sendable {
    private var paths: [String: String] = [:]

    public init() {}

    /// Every note and picture under `root`, except hidden folders; at most `limit` files.
    public init(scanning root: URL, limit: Int = 30_000) {
        guard let files = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return }
        var count = 0
        for case let file as URL in files {
            count += 1
            if count > limit { break }
            let name = file.lastPathComponent.lowercased()
            guard name.hasSuffix(".md") || isImageName(name) else { continue }
            guard let path = relativeFilePath(file, in: root) else { continue }
            // The disk may spell "à" in two ways; the notes spell it in one
            let relative = path.precomposedStringWithCanonicalMapping
            for key in Self.keys(relative) where paths[key].map({ $0.count > relative.count }) ?? true {
                paths[key] = relative
            }
        }
    }

    /// A file that is being written now: it wins over any other with the same name.
    public mutating func add(_ relative: String) {
        for key in Self.keys(relative) { paths[key] = relative }
    }

    /// "Nota", "Nota.md", "Cartella/Nota" or "foto.jpg" → its path inside the notes folder.
    public func resolve(_ name: String) -> String? {
        let key = name.precomposedStringWithCanonicalMapping.lowercased()
        return paths[key] ?? paths[(key as NSString).lastPathComponent]
    }

    /// The names a file is found by: with and without ".md", alone and with its folders
    private static func keys(_ relative: String) -> [String] {
        let lower = relative.precomposedStringWithCanonicalMapping.lowercased()
        var keys = [lower, (lower as NSString).lastPathComponent]
        if lower.hasSuffix(".md") { keys += keys.map { String($0.dropLast(3)) } }
        return keys
    }
}
