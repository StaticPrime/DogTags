import DogTagsKit
import Foundation

/// What an import does, in words.
enum ImportSummary {
    static func count(_ number: Int, _ thing: String) -> String { number == 1 ? "1 \(thing)" : "\(number.formatted()) \(thing)s" }

    /// Before: "Adds 480 records, updates 20 and deletes 2. 3 are the same already. 1 empty row is left out."
    static func forecast(_ result: ImportResult) -> String {
        var parts: [String] = []
        for (number, verb) in [(result.added, "adds"), (result.updated, "updates"), (result.removed, "deletes")] where number > 0 {
            parts.append(parts.isEmpty ? "\(verb) \(count(number, "record"))" : "\(verb) \(number.formatted())")
        }
        var sentences = [parts.isEmpty ? "Nothing changes." : capitalized(parts.formatted(.list(type: .and))) + "."]
        if result.unchanged > 0 { sentences.append(result.unchanged == 1 ? "1 is the same already." : "\(result.unchanged.formatted()) are the same already.") }
        if result.skipped > 0 { sentences.append("\(count(result.skipped, "empty row")) \(result.skipped == 1 ? "is" : "are") left out.") }
        return sentences.joined(separator: " ")
    }

    /// After, in a few words: "480 added, 20 updated".
    static func outcome(_ result: ImportResult) -> String {
        let parts = [(result.added, "added"), (result.updated, "updated"), (result.removed, "deleted")].filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.1)" }
        return parts.isEmpty ? "Nothing had changed" : parts.joined(separator: ", ")
    }

    /// What to say afterwards when something was left out or needs a look; nil when nothing was.
    /// `leftOut` names a database's columns that hold no text, when that hasn't been said before.
    static func afterwards(_ result: ImportResult, leftOut: [String] = []) -> (message: String, detail: String)? {
        guard result.skipped > 0 || !result.warnings.isEmpty || !leftOut.isEmpty else { return nil }
        var lines: [String] = []
        if let left = DatabaseNames.note(leftOut: leftOut) { lines.append(left) }
        if result.skipped > 0 { lines.append("\(count(result.skipped, "row")) with nothing in \(result.skipped == 1 ? "it was" : "them were") left out.") }
        if !result.warnings.isEmpty {
            // The rest stay readable in an alert.
            let shown = result.warnings.prefix(12)
            lines.append(contentsOf: shown)
            if result.warnings.count > shown.count, let last = result.warnings.last {
                lines.append(last.hasPrefix("and ") ? "And more like these." : "And \(result.warnings.count - shown.count) more like these.")
            }
            if result.warnings.contains(where: { $0.contains("isn’t a") }) { lines.append("These values were kept just as they are.") }
        }
        return ("\(outcome(result)).", lines.joined(separator: "\n"))
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}
