import Foundation

/// Names for files made one a badge, each after its person: safe in any folder, and no two the same.
public enum ExportFileNames {
    /// The most of a name that's kept, in UTF-8 bytes: a file's whole name can take 255, and a side, a number and an extension
    /// come after it.
    static let longest = 180

    /// `titles` as file names without extensions, in the same order. Two people with one name get "Ana Silva" and "Ana Silva 2".
    public static func unique(_ titles: [String]) -> [String] {
        // Names that are taken as they are go first, so "Ana Silva 2" is never given to someone when another is called that.
        let safe = titles.map(self.safe)
        var taken = Set<String>(), names = [String?](repeating: nil, count: titles.count)
        for (index, name) in safe.enumerated() where taken.insert(key(name)).inserted { names[index] = name }
        var next: [String: Int] = [:]
        for (index, name) in safe.enumerated() where names[index] == nil {
            var number = next[key(name)] ?? 2
            while !taken.insert(key("\(name) \(number)")).inserted { number += 1 }
            next[key(name)] = number + 1
            names[index] = "\(name) \(number)"
        }
        return names.map { $0 ?? "Badge" }
    }

    /// A title without what a file's name can't have or would hide it: slashes, colons, line breaks and other characters that
    /// don't show, and a period or spaces at its ends.
    public static func safe(_ title: String) -> String {
        var name = ""
        for scalar in title.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: name.append(" ")
            // Marks that turn the direction of what follows them would show a name as something it isn't.
            case .format where scalar != "\u{200D}" && scalar != "\u{200C}": break
            // Macs' disks refuse a name with a character Unicode hasn't given out, or that this macOS doesn't know yet (a new emoji
            // from a newer device), and one refused file would stop everyone's.
            case .unassigned: break
            default:
                switch scalar {
                case "/", ":", "\\": name.append("-")
                default: name.unicodeScalars.append(scalar)
                }
            }
        }
        name = trimmed(name)
        while name.utf8.count > longest { name.removeLast() }
        name = trimmed(name)
        return name.isEmpty ? "Badge" : name
    }

    private static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    }

    /// What names are compared by: most Macs' disks take "ANA" and "ana", and "é" written either way, for the same name.
    private static func key(_ name: String) -> String {
        name.folding(options: .caseInsensitive, locale: nil).precomposedStringWithCanonicalMapping
    }
}
