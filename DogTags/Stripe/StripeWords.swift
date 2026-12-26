import DogTagsKit

/// What the Magnetic Stripe sheet says about a track: what's on it for the person shown, how much of it that fills, and what's
/// wrong, in plain words.
struct StripeTrackStatus: Equatable {
    /// What a reader gets for the person shown.
    var example = ""
    /// How much of the track that takes.
    var count = 0
    var problems: [String] = []
    /// What's worth knowing that isn't wrong.
    var notes: [String] = []

    /// `name` is nil for an invented person, who has each field's name for its value: only what's wrong whoever it's for is said
    /// then. `report` is about every record, once it's known.
    init(_ track: StripeTrack, text: String, data: BadgeData, person: BadgeRecord, name: String?, report: StripeReport?, context: ValueContext) {
        guard !text.isEmpty else { return }
        let merged = data.barcodeValue(text, for: person, context: context)
        example = track.written(merged)
        count = merged.count
        if track.changesLetters(of: merged) { notes.append("Small letters are written as capitals.") }

        for token in FieldTokens.tokens(in: text) {
            guard let field = data.field(named: token.name), field.kind == .picture else { continue }
            problems.append("“\(field.name)” is a picture, so nothing is written for it.")
            break
        }
        let usesFields = data.usesFields(in: text)
        var asker = person
        if name == nil { for field in data.fields where field.kind == .text { asker[field.id] = "" } }
        let kinds = data.stripeProblems(text, on: track, for: asker, context: context)
        let stray = kinds.lazy.compactMap { if case let .unknownField(name) = $0 { name } else { nil } }.first
        if let stray { problems.append("There’s no field called “\(stray)”.") }
        var isRefused = false, isBlank = false
        for kind in kinds {
            switch kind {
            case let .stripe(error):
                // The braces of a field that isn't there can't be written either, which says nothing more.
                if stray != nil, case .characterNotAllowed("{", _) = error { continue }
                isRefused = true
                problems.append((usesFields ? name.map { "\($0): " } ?? "" : "") + Self.sentence(for: error))
            case let .emptyField(id):
                guard let name, let field = data.field(id: id) else { continue }
                isBlank = true
                problems.append("\(name)’s \(field.name) is empty.")
            case let .unknownFormula(id):
                guard let field = data.field(id: id) else { continue }
                isBlank = true
                problems.append("This version of DogTags can’t work out \(field.name), so nothing is written for it.")
            default: break
            }
        }

        guard usesFields, let report else { return }
        let total = report.count.formatted(), all = report[track]
        if let first = all.firstFailure, all.failures > 1 || first.record != person.id {
            problems.append("It can’t be written for \(all.failures == report.count ? "any of the" : "\(all.failures.formatted()) of") \(total) records."
                + (isRefused ? "" : " \(first.title): \(Self.sentence(for: first.error))"))
        }
        if all.blanks > (isBlank ? 1 : 0) { problems.append("Part of it is empty for \(all.blanks.formatted()) of \(total) records.") }
    }

    /// An error in words, saying of an accented letter that it's the accent that's in the way.
    private static func sentence(for error: StripeError) -> String {
        guard case let .characterNotAllowed(character, .one) = error, character.isLetter, !character.isASCII,
              String(character).folding(options: .diacriticInsensitive, locale: nil).allSatisfy(\.isASCII) else { return error.localizedDescription }
        return "\(error.localizedDescription) Stripes have no accented letters."
    }
}

extension StripeTrack {
    /// What it takes, for under its title.
    var takes: String {
        switch self {
        case .one: "Letters, digits and most punctuation"
        case .two, .three: "Digits and : < = >"
        }
    }
}

/// Which printers can write a stripe as a card prints, and how that's said.
struct StripeWriter: Equatable {
    var name: String
    var tracks: [StripeTrack]
    /// Whether it's only written with DogTags' own driver, and not from the print panel.
    var isDirect = false

    /// Nil for a printer whose driver takes nothing for a stripe.
    init?(name: String, profile: PrinterProfile) {
        let tracks = StripeTrack.allCases.filter(profile.writes)
        guard !tracks.isEmpty else { return nil }
        self.name = name
        self.tracks = tracks
        isDirect = profile.isDirect
    }

    /// The ones among a Mac's printers. One that's only plugged in, and not set up, writes nothing yet, unless DogTags prints to it by itself.
    static func all(of printers: [PrinterRegistry.Printer]) -> [StripeWriter] {
        printers.compactMap { printer in
            if printer.report.queue != nil, let writer = StripeWriter(name: printer.name, profile: printer.profile) { return writer }
            guard let match = printer.profile.match, let model = match.model, let direct = PrinterProfile.direct(model, of: match.maker) else { return nil }
            return StripeWriter(name: printer.name, profile: direct)
        }
    }

    /// Whether anything here can write a stripe with something on `used`. `writers` are the printers that can write some track.
    static func note(for used: [StripeTrack], writers: [StripeWriter], isLooking: Bool = false) -> String {
        let able = writers.filter { writer in used.allSatisfy(writer.tracks.contains) }
        if !able.isEmpty {
            // Drivers offer it for every printer of a model, and most of those have no encoder in them.
            return "\(names(able)) can write this as each card prints, if there’s a stripe encoder in the printer."
        }
        if let writer = writers.first {
            let tracks = writer.tracks.map { "\($0.rawValue)" }.formatted(.list(type: .and))
            return "“\(writer.name)” can only write \(writer.tracks.count == 1 ? "track" : "tracks") \(tracks). The rest stays in the badge, and cards print without it."
        }
        if isLooking { return "Looking at this Mac’s printers…" }
        return "No printer on this Mac can write this from DogTags. It stays in the badge, and cards print without it."
    }

    private static func names(_ writers: [StripeWriter]) -> String {
        func name(_ writer: StripeWriter) -> String { "“\(writer.name)”" + (writer.isDirect ? " (with Print Directly)" : "") }
        let shown = writers.count > 3 ? writers.prefix(2).map(name) + ["\(writers.count - 2) more printers"] : writers.map(name)
        return shown.formatted(.list(type: .and))
    }
}

/// The fields a track's Insert Field menu offers. Dates come in the ways a stripe can hold them: as they're shown on a card, they
/// have letters, slashes or dashes that tracks 2 and 3 can't.
enum StripeFields {
    private static let patterns = [("yyyyMMdd", "Year, Month, Day"), ("yyMM", "Year, Month"), ("MMyy", "Month, Year"), ("MMddyyyy", "Month, Day, Year"),
                                   ("ddMMyyyy", "Day, Month, Year"), ("yyyy", "Year")]

    static func choices(for data: BadgeData, context: ValueContext = ValueContext()) -> [InsertFieldChoice] {
        let today = data.exampleRecord(context: context)
        return InsertFieldChoice.choices(for: data.fields, context: context).map { choice in
            guard !choice.styles.isEmpty, let field = data.field(id: choice.id) else { return choice }
            let styles = patterns.map { pattern, title in
                let token = FieldTokens.token(for: field, format: pattern)
                return InsertFieldChoice.Style(title: "\(title) (\(data.barcodeValue(token, for: today, context: context)))", token: token)
            }
            return InsertFieldChoice(id: choice.id, name: choice.name, symbolName: choice.symbolName, token: choice.token, styles: styles)
        }
    }
}
