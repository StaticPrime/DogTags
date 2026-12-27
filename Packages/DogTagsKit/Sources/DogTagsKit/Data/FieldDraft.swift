import Foundation

/// A badge's fields while they're being edited. They're changed here freely, with names half typed or taken for a moment, and
/// put into the badge all at once: every use of a renamed field follows it, and the records are kept in step.
public struct FieldDraft: Sendable {
    /// The badge as it was when the editing began.
    public let design: BadgeDesign
    /// The fields as they are now, in order, their names as they're typed.
    public private(set) var fields: [DataField]
    /// Serial numbers to give to the records that have none.
    public private(set) var numbered: Set<FieldID> = []

    /// Why fields can't have the names they have now, by field.
    public private(set) var nameProblems: [FieldID: String] = [:]

    private let originals: [FieldID: DataField]
    /// The name computed text has for each field: its last one that could be used.
    private var known: [FieldID: String]
    /// The last name deleted fields had that could be used. What names them on the card is left with that one.
    private var dropped: [FieldID: String] = [:]
    /// The field being renamed, with the names and formulas from before, so a name's letters along the way ("N", "Na") don't
    /// catch words in braces that were never this field.
    private var renaming: (id: FieldID, known: [FieldID: String], formulas: [FieldID: String])?

    /// The longest name. Names head columns and are typed in text.
    public static let longestName = 80
    public static let serialDigits = 1...30
    /// The largest number to start counting from, and the most to count by.
    public static let serialNumbers = 0...999_999_999_999
    public static let serialSteps = 1...100_000
    /// The most years, months or days in a computed date.
    public static let spans = 0...10_000

    public init(_ design: BadgeDesign) {
        self.design = design
        fields = design.data.fields
        originals = Dictionary(design.data.fields.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        known = originals.mapValues(\.name)
        findNameProblems()
    }

    public func field(_ id: FieldID?) -> DataField? { id.flatMap { id in fields.first { $0.id == id } } }

    /// The records with the fields as they are now, for trying them out.
    public var data: BadgeData { BadgeData(fields: fields, records: design.data.records) }

    public var isChanged: Bool { fields != design.data.fields || !numbered.isEmpty }

    // MARK: Changes

    /// Adds a field at the end, with a name of its own. Returns its id.
    @discardableResult
    public mutating func add(_ kind: FieldKind = .text, named name: String = "New Field") -> FieldID {
        renaming = nil
        let field = DataField(name: unusedName(name), kind: kind)
        fields.append(field)
        known[field.id] = field.name
        findNameProblems()
        if kind == .serial { numbered.insert(field.id) }
        return field.id
    }

    /// `name`, or with a number after it when a field has it.
    private func unusedName(_ name: String) -> String {
        let taken = Set(fields.map { BadgeData.key(for: $0.name) })
        guard taken.contains(BadgeData.key(for: name)) else { return name }
        // One more number than there are fields, so one of them is free.
        return (2...(fields.count + 2)).lazy.map { "\(name) \($0)" }.first { !taken.contains(BadgeData.key(for: $0)) } ?? name
    }

    public mutating func remove(_ id: FieldID) {
        renaming = nil
        fields.removeAll { $0.id == id }
        numbered.remove(id)
        if originals[id] != nil { dropped[id] = known[id] }
        known[id] = nil
        // Another field may have been waiting for its name.
        followNames()
    }

    /// Puts the fields in this order. Ones left out keep their order after the rest.
    public mutating func reorder(_ ids: [FieldID]) {
        let places = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        fields = fields.enumerated().sorted { first, second in
            (places[first.element.id] ?? ids.count + first.offset) < (places[second.element.id] ?? ids.count + second.offset)
        }.map(\.element)
    }

    /// Takes a name as it's being typed. Computed text that names the field follows it, once the name can be used.
    public mutating func rename(_ id: FieldID, to name: String) {
        guard let place = fields.firstIndex(where: { $0.id == id }), fields[place].name != name else { return }
        if renaming?.id != id {
            let formulas = fields.compactMap { field in if case let .combined(text)? = field.formula { (field.id, text) } else { nil } }
            renaming = (id, known, Dictionary(formulas, uniquingKeysWith: { first, _ in first }))
        }
        fields[place].name = name
        followNames()
    }

    /// Has computed text name the fields by the names they have now. A field whose name can't be used yet keeps its last one.
    private mutating func followNames() {
        findNameProblems()
        let before = renaming?.known ?? known
        let changed = fields.filter { nameProblems[$0.id] == nil && before[$0.id] != nil && before[$0.id] != $0.name.trimmed }
        known = before
        for field in changed { known[field.id] = field.name.trimmed }
        for index in fields.indices {
            guard case let .combined(current)? = fields[index].formula else { continue }
            // Names can be swapped between fields, so each is first given one no one else has.
            var text = renaming?.formulas[fields[index].id] ?? current
            for (number, field) in changed.enumerated() { text = FieldTokens.renaming(before[field.id] ?? "", to: Self.passingName(number), in: text) }
            for (number, field) in changed.enumerated() { text = FieldTokens.renaming(Self.passingName(number), to: field.name, in: text) }
            if text != current { fields[index].formula = .combined(text) }
        }
    }

    /// Makes the field another kind, with the usual settings for it. Going back to the kind it was brings its own settings back.
    public mutating func setKind(_ kind: FieldKind, of id: FieldID) {
        guard let place = fields.firstIndex(where: { $0.id == id }), fields[place].kind != kind else { return }
        renaming = nil
        let name = fields[place].name
        if var original = originals[id], original.kind == kind {
            original.name = name
            fields[place] = original
            numbered.remove(id)
            return
        }
        let wasDate = fields[place].isDate, format = fields[place].format
        fields[place] = DataField(id: id, name: name, kind: kind)
        if wasDate, fields[place].isDate { fields[place].format = format }
        if kind == .serial { numbered.insert(id) } else { numbered.remove(id) }
    }

    /// Changes a serial number's settings, keeping them to what can be printed.
    public mutating func setSerial(_ serial: SerialFormat, of id: FieldID) {
        guard let place = fields.firstIndex(where: { $0.id == id }), fields[place].kind == .serial else { return }
        renaming = nil
        var serial = serial
        serial.digits = min(max(serial.digits, Self.serialDigits.lowerBound), Self.serialDigits.upperBound)
        serial.next = min(max(serial.next, Self.serialNumbers.lowerBound), Self.serialNumbers.upperBound)
        serial.step = min(max(serial.step, Self.serialSteps.lowerBound), Self.serialSteps.upperBound)
        fields[place].serial = serial
    }

    public mutating func setFormula(_ formula: FieldFormula, of id: FieldID) {
        guard let place = fields.firstIndex(where: { $0.id == id }), fields[place].kind == .computed else { return }
        renaming = nil
        fields[place].formula = formula
        if !fields[place].isDate { fields[place].format = nil }
    }

    /// How the field's dates or numbers are written on the card; nil or nothing typed for the usual way.
    public mutating func setFormat(_ format: String?, of id: FieldID) {
        guard let place = fields.firstIndex(where: { $0.id == id }), fields[place].hasFormat else { return }
        renaming = nil
        fields[place].format = format?.trimmed.isEmpty == false ? format : nil
    }

    /// Whether records with no value for a serial number are given the next ones.
    public mutating func setNumbered(_ on: Bool, _ id: FieldID) {
        if on, field(id)?.kind == .serial { numbered.insert(id) } else { numbered.remove(id) }
    }

    // MARK: What's wrong

    /// Finds why fields can't have their names. Of two with one name, the one that had it first may keep it.
    private mutating func findNameProblems() {
        nameProblems = [:]
        var holders: [String: DataField] = [:]
        let keys = fields.map { BadgeData.key(for: $0.name) }
        /// Whether a field had this name when the editing began.
        func hadName(_ index: Int) -> Bool { originals[fields[index].id].map { BadgeData.key(for: $0.name) == keys[index] } ?? false }
        let places = fields.indices.filter(hadName) + fields.indices.filter { !hadName($0) }
        for index in places {
            let field = fields[index], name = field.name.trimmed
            nameProblems[field.id] = if name.isEmpty {
                "Give the field a name."
            } else if name.contains(where: { "{}|".contains($0) }) {
                "A field’s name can’t have {, } or | in it."
            } else if !FieldTokens.isValidName(name) {
                "A field’s name has to be letters or numbers on one line."
            } else if name.count > Self.longestName, originals[field.id]?.name != field.name {
                "Keep the name to \(Self.longestName) characters."
            } else if let other = holders[keys[index]] {
                "Another field is called “\(other.name.trimmed)”."
                    + (other.name.trimmed == name ? "" : " Capitals don’t make a different name.")
            } else {
                nil
            }
            if !name.isEmpty, holders[keys[index]] == nil { holders[keys[index]] = field }
        }
    }

    /// Whether every name can be used, so the draft can go into the badge.
    public var canApply: Bool { nameProblems.isEmpty }

    /// The first field whose name can't be used.
    public var firstProblem: FieldID? { fields.first { nameProblems[$0.id] != nil }?.id }

    /// What keeps a computed field from having a value, or a format from being used; nil when nothing does. The badge can be
    /// left this way.
    public func settingsProblem(of id: FieldID) -> String? {
        guard let field = field(id) else { return nil }
        if let format = field.format, !field.canUse(format) {
            return field.isDate ? "That isn’t a way to write a date, so the usual one is used." : "That isn’t a way to write a number, so it’s shown as typed."
        }
        if field.hasUnknownFormula { return "It was made with a newer version of DogTags, and this one can’t work it out, so it’s blank." }
        let index = FieldIndex.index(for: fields)
        if let place = index.index(of: id), index.isCircular(place) { return "It’s worked out from itself, so it has no value." }
        switch field.formula {
        case let .dateAfter(base?, _, _, _)?:
            guard let start = self.field(base) else { return "The date it counted from is gone. Choose another." }
            return start.isDate ? nil : "“\(start.name)” isn’t a date field, so only values that look like dates are counted from."
        case let .combined(text)?:
            if text.trimmed.isEmpty { return "Type the text, with fields’ names in braces." }
            var missing: [String] = []
            for token in FieldTokens.tokens(in: text) {
                guard let used = data.field(named: token.name) else {
                    if !missing.contains("“\(token.name)”") { missing.append("“\(token.name)”") }
                    continue
                }
                if used.kind == .picture { return "“\(used.name)” holds pictures, so it adds nothing to text." }
            }
            return missing.isEmpty ? nil : "There’s no field called \(Wording.list(missing).replacingOccurrences(of: " and ", with: " or "))."
        default: return nil
        }
    }

    // MARK: Where it's used

    /// Everywhere a field is used: on the card, its magnetic stripe, its chip and the Wallet pass, and by computed fields as they are now.
    public func uses(of id: FieldID) -> [FieldUse] {
        guard let field = field(id) else { return [] }
        let key = BadgeData.key(for: known[id] ?? field.name)
        let computed = fields.filter { other in
            guard other.id != id else { return false }
            switch other.formula {
            case let .dateAfter(base, _, _, _)?: return base == id
            case let .combined(text)?: return FieldTokens.tokens(in: text).contains { BadgeData.key(for: $0.name) == key }
            default: return false
            }
        }
        return design.layerUses(of: id) + [design.stripeUse(of: id)].compactMap(\.self) + design.chipUses(of: id) + design.passUses(of: id)
            + computed.map { .field($0.name.trimmed) }
    }

    /// How many records have a value or a picture for the field.
    public func filledCount(of id: FieldID) -> Int {
        guard let original = originals[id] else { return 0 }
        switch original.kind {
        case .picture: return design.data.records.count { $0.pictures[id] != nil }
        case .computed: return 0
        default: return design.data.records.count { $0.values[id] != nil }
        }
    }

    /// What deleting a field would take with it, to ask about first; nil when nothing would be missed.
    public func deletionWarning(for id: FieldID) -> String? {
        let uses = uses(of: id)
        var sentences: [String] = []
        if !uses.isEmpty { sentences.append("It’s used by \(Wording.list(uses.map(\.place))).") }
        if let lost = lostValues(of: id) { sentences.append(lost) }
        if let link = lostLink(for: id) { sentences.append(link) }
        if uses.contains(where: \.isNamed), let name = known[id]?.trimmed { sentences.append("Where it’s named, {\(name)} stays as typed.") }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    /// What making the field another kind would take with it, to ask about first; nil when nothing.
    public func kindWarning(for id: FieldID, to kind: FieldKind) -> String? {
        guard let original = originals[id], Store(original.kind) != Store(kind), field(id).map({ Store($0.kind) == Store(original.kind) }) == true else { return nil }
        let sentences = [lostValues(of: id), kind.isTyped ? nil : lostLink(for: id)].compactMap(\.self)
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    private func lostValues(of id: FieldID) -> String? {
        let count = filledCount(of: id)
        guard count > 0, let original = originals[id] else { return nil }
        let what = original.kind == .picture ? "a picture" : "a value"
        return "\(Wording.count(count, "record has", "records have")) \(what) for it, which will be deleted."
    }

    /// What goes with the linked file's or database's column for the field.
    private func lostLink(for id: FieldID) -> String? {
        guard let source = design.data.source, source.options.columns.contains(where: { $0.field == id }) || source.matchedField == id else { return nil }
        guard design.removingField(id).data.source == nil else { return "It’s no longer read from “\(source.fileName)”." }
        return "The link to “\(source.fileName)” goes with it, because "
            + (source.matchedField == id ? "its rows are matched by this field." : "nothing else is read from the \(source.database == nil ? "file" : "database").")
    }

    /// How many records have a value that doesn't fit the kind the field is now: "soon" for a date.
    public func unreadCount(of id: FieldID, context: ValueContext = ValueContext()) -> Int {
        guard let field = field(id), let original = originals[id], original.kind.isTyped, field.kind == .date || field.kind == .number else { return 0 }
        let formats = LocaleFormats.formats(for: context.locale)
        return design.data.records.count { record in
            guard let value = record.values[id], !value.trimmed.isEmpty else { return false }
            return field.kind == .number ? formats.number(from: value) == nil
                : CivilDate(stored: value) == nil && BadgeData.storedDate(from: value, context: context) == nil
        }
    }

    // MARK: Putting it in the badge

    /// What records keep for a kind of field.
    private enum Store {
        case value, picture, nothing

        init(_ kind: FieldKind) { self = kind == .picture ? .picture : kind == .computed ? .nothing : .value }
    }

    /// `current` with the edited fields in place of its own: deleted fields and their values gone, renamed ones renamed
    /// everywhere, values kept in step with a changed kind, and records given their serial numbers. Fields added to the badge
    /// since the editing began are kept. Unchanged while a name can't be used.
    public func applied(to current: BadgeDesign, context: ValueContext = ValueContext()) -> BadgeDesign {
        guard isChanged, canApply else { return current }
        var design = current
        let kept = Set(fields.map(\.id))
        // Names can be swapped between fields, so each is first given one no one else has.
        let renamed = fields.filter { field in originals[field.id].map { $0.name != field.name.trimmed } ?? false }
        for (number, field) in renamed.enumerated() { design = design.renamingField(field.id, to: Self.passingName(number)) }
        for id in originals.keys where !kept.contains(id) {
            if let name = dropped[id], data.field(named: name) == nil { design = design.renamingField(id, to: name) }
            design = design.removingField(id)
        }
        let changes = fields.compactMap { field in originals[field.id].flatMap { $0.kind == field.kind ? nil : (id: field.id, from: $0.kind, to: field.kind) } }
        for change in changes where !change.to.isTyped && change.from.isTyped { design.data.source = design.removingField(change.id).data.source }
        var names = Set(fields.map { BadgeData.key(for: $0.name) })
        // A field that came in meanwhile gives way to one named here.
        let others = design.data.fields.filter { originals[$0.id] == nil && !kept.contains($0.id) }
        for other in others where !names.insert(BadgeData.key(for: other.name)).inserted {
            let free = (2...(names.count + 2)).lazy.map { "\(other.name) \($0)" }.first { !names.contains(BadgeData.key(for: $0)) } ?? other.name
            design = design.renamingField(other.id, to: free)
            names.insert(BadgeData.key(for: free))
        }
        for field in renamed { design = design.renamingField(field.id, to: field.name) }
        design.data.fields = fields.map { field in
            var field = field
            field.name = field.name.trimmed
            return field
        } + design.data.fields.filter { field in others.contains { $0.id == field.id } }
        for change in changes { Self.convert(&design, field: change.id, from: change.from, to: change.to, context: context) }
        for id in numbered { Self.number(&design.data, field: id) }
        return design
    }

    /// A name no one types, for a moment.
    private static func passingName(_ number: Int) -> String { "\u{E000}\(number)\u{E000}" }

    /// Keeps the records in step with a field that's now another kind.
    private static func convert(_ design: inout BadgeDesign, field id: FieldID, from old: FieldKind, to new: FieldKind, context: ValueContext) {
        let isLost = Store(old) != Store(new)
        // A date or a number is written out for fields that keep what's typed, and read for one that keeps dates or numbers.
        let dates = BadgeData(fields: [DataField(id: id, name: "", kind: .date)])
        for index in design.data.records.indices {
            if isLost {
                if design.data.records[index].values[id] != nil { design.data.records[index].values[id] = nil }
                if design.data.records[index].pictures[id] != nil { design.data.records[index].pictures[id] = nil }
            } else if let value = design.data.records[index].values[id] {
                let typed = switch old {
                case .date where new != .date: dates.displayValue(of: dates.fields[0], in: design.data.records[index], context: context)
                case .number: BadgeData.shownNumber(from: value, context: context) ?? value
                default: value
                }
                design.data.records[index][id] = BadgeData.storedValue(from: typed, kind: new, context: context)
            }
        }
        // A card's number is typed in, as it were.
        if !new.isTyped { design.stopKeepingChipNumber(in: id) }
        guard old == .picture else { return }
        design.pass?.letGo(of: id)
        for side in design.sides {
            for layer in design[side].allLayers where layer.placeholder?.field == id {
                design[side].updateLayer(id: layer.id) { $0.placeholder?.field = nil }
            }
        }
    }

    /// Gives the next serial numbers to records without one, in order, passing over numbers someone has.
    private static func number(_ data: inout BadgeData, field id: FieldID) {
        guard let place = data.fields.firstIndex(where: { $0.id == id }), data.fields[place].kind == .serial, var serial = data.fields[place].serial else { return }
        var used = Set(data.records.compactMap { $0.values[id].map(BadgeData.key) })
        for index in data.records.indices where data.records[index][id].trimmed.isEmpty {
            var text = serial.take()
            // Each number taken is new, so there's a free one before they've all been passed.
            var tries = used.count
            while tries > 0, !used.insert(BadgeData.key(for: text)).inserted {
                text = serial.take()
                tries -= 1
            }
            used.insert(BadgeData.key(for: text))
            data.records[index][id] = text
        }
        data.fields[place].serial = serial
    }
}

extension LinkedSource {
    /// The field the file's rows are matched by, when refreshing updates records.
    var matchedField: FieldID? { if case let .update(field, _) = options.mode { field } else { nil } }
}
