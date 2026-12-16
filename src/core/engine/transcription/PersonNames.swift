import Foundation

/// Plausible display name: a few words of letters, no addresses or numbers.
public func looksLikeName(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    let letters = trimmed.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
    let digits = trimmed.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count
    let words = trimmed.split(separator: " ").count
    return letters >= 3 && digits == 0 && !trimmed.contains("@") && (1...5).contains(words) && trimmed.count <= 40
}

/// Words that look like a person's name on screen but are part of the Teams or macOS interface.
let interfacePhrases: Set<String> = [
    "Microsoft Teams", "Microsoft Outlook", "Microsoft Word", "Microsoft Excel", "Microsoft PowerPoint",
    "Google Chrome", "Visual Studio Code", "Take Control", "Raise Hand", "Dial Pad", "Do Not Disturb",
]

/// Single words of macOS menus and app search bars ("Bookmarks Profiles", "Search NOVA") that never appear in names.
let interfaceWords: Set<String> = [
    "File", "Edit", "View", "History", "Bookmarks", "Profiles", "Tab", "Window", "Help", "Go", "Format", "Tools",
    "Search", "Settings", "Preferences", "Share", "Insert",
]

/// Stricter than `looksLikeName`: two to four capitalised words, as display names are ("Melchior Negri").
public func looksLikePersonName(_ text: String) -> Bool {
    let words = text.trimmingCharacters(in: .whitespaces).split(separator: " ")
    guard (2...4).contains(words.count), looksLikeName(text), !interfacePhrases.contains(text),
          !words.contains(where: { interfaceWords.contains(String($0)) })
    else { return false }
    return words.allSatisfy { word in
        guard let first = word.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first) else { return false }
        return word.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) || "'-.".unicodeScalars.contains($0) }
    }
}

/// A tile label as OCR reads it, without what the icons around the name turn into: a stray dash or dot before it,
/// a letter or two or a symbol after it ("Kristoffer ... e", "Donati Maria Serena ie", "Kristoffer ... «").
/// Lowercase particles inside a name and the dots of a cut name stay.
public func cleanTileName(_ text: String) -> String {
    var words = text.trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
    func isNoise(_ word: String) -> Bool {
        (word.count <= 2 && word.allSatisfy(\.isLowercase))
            || (!word.contains(where: \.isLetter) && !word.allSatisfy { $0 == "." || $0 == "…" })
    }
    while let last = words.last, words.count > 1, isNoise(last) { words.removeLast() }
    var name = words.joined(separator: " ")
    while let first = name.first, !first.isLetter { name.removeFirst() }
    return name
}

/// A name as Meet writes it under a tile: two to four capitalised words, maybe cut short ("Ferruccio B...").
public func looksLikeTileLabel(_ text: String) -> Bool {
    var name = text.trimmingCharacters(in: .whitespaces)
    for ending in ["...", "…"] where name.hasSuffix(ending) { name = String(name.dropLast(ending.count)) }
    guard let first = name.split(separator: " ").first, first.count >= 2 else { return false }
    return looksLikePersonName(name)
}

/// Two readings of the same name: cut short ("Ferruccio B..." and "Ferruccio Bellanti"), missing letters at
/// the start ("ucio Cavallin"), the cut's dots read as a letter ("Lucio Cavall"), or one letter misread.
/// Different people sharing a first name ("Ferruccio Rossi", "Ferruccio Bellanti") stay apart.
public func samePerson(_ a: String, _ b: String) -> Bool {
    let (x, y) = (Array(a.lowercased().filter(\.isLetter)), Array(b.lowercased().filter(\.isLetter)))
    guard x.count >= 4, y.count >= 4 else { return x == y }
    let (short, long) = x.count <= y.count ? (x, y) : (y, x)
    if String(long).contains(String(short)) { return true }
    if short.count >= 8, "li".contains(short.last!), long.starts(with: short.dropLast()) { return true }
    return short.count >= 8 && long.count - short.count <= 1 && editDistance(short, long) <= 1
}

func editDistance(_ a: [Character], _ b: [Character]) -> Int {
    var row = Array(0...b.count)
    for i in 1...max(a.count, 1) where !a.isEmpty {
        var previous = row[0]
        row[0] = i
        for j in 1...max(b.count, 1) where !b.isEmpty {
            let current = row[j]
            row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
            previous = current
        }
    }
    return row[b.count]
}
