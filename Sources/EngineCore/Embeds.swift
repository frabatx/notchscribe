import Foundation

/// Pictures embedded by their file name only (`![[nome.jpg]]`): Obsidian finds them wherever they are in the
/// vault, and they keep working when the note moves to another folder.
public func embedsByName(_ markdown: String, images: [String]) -> String {
    var text = markdown
    for image in images {
        let name = (image as NSString).lastPathComponent
        let pattern = #"!\[\[[^\]|]*/"# + NSRegularExpression.escapedPattern(for: name) + #"(\|[^\]]*)?\]\]"#
        text = text.replacingOccurrences(of: pattern, with: "![[\(name)$1]]", options: .regularExpression)
    }
    return text
}
