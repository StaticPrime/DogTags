import DogTagsKit
import Foundation
import Observation

/// The Smart Card sheet's state: where each chip's number goes, what phones are told, and what goes in the sectors and files door readers use.
/// Nothing reaches the badge until Done.
@Observable
final class SmartCardSheetModel {
    enum NumberPlace: Hashable {
        case nowhere
        case field(FieldID)
        /// A field that's added to the badge with the rest.
        case new
    }

    var numberPlace: NumberPlace
    var newFieldName: String { didSet { if newFieldName.count > 100 { newFieldName = String(newFieldName.prefix(100)) } } }
    var numberFormat: ChipNumberFormat
    private(set) var messages: [ChipMessage]
    private(set) var sectors: [ChipSector]
    private(set) var files: [ChipFile]
    /// Whether the sectors are in view. They're for the few who know what they are.
    var showsSectors: Bool
    /// The same for the files.
    var showsFiles: Bool
    /// How the numbers of applications and files are shown and typed.
    var numbering = FileNumbering.hexadecimal
    /// How it comes out for everyone, once that's been looked at.
    var report: ChipReport?

    /// The badge's recipe as the sheet opened; nil when it has none.
    @ObservationIgnored let original: ChipRecipe?
    @ObservationIgnored let data: BadgeData
    /// Whose card is shown: the person on the card, or else the first. An invented one when there are no records.
    @ObservationIgnored let person: BadgeRecord
    /// Nil for the invented one.
    @ObservationIgnored let personName: String?
    @ObservationIgnored let context: ValueContext
    @ObservationIgnored let keys: SectorKeys
    @ObservationIgnored private let newField = FieldID()

    /// The most that's kept of what's typed or pasted: more than any card holds, and little enough to be quick.
    static let longest = 2_000
    static let mostMessages = 10
    static let mostSectors = 40
    /// As many as an application takes.
    static let mostFiles = 32

    init(design: BadgeDesign, shown: BadgeRecord?, context: ValueContext = ValueContext(), keys: SectorKeys = .shared) {
        let recipe = design.chip ?? ChipRecipe()
        original = design.chip
        data = design.data
        self.context = context
        self.keys = keys
        // A field that's gone since is no field.
        numberPlace = recipe.numberField.flatMap(design.data.field(id:)).map { .field($0.id) } ?? .nowhere
        numberFormat = recipe.numberFormat
        messages = recipe.messages
        sectors = recipe.sectors
        files = recipe.files
        showsSectors = recipe.sectors.contains { !$0.words.isEmpty }
        showsFiles = recipe.files.contains { !$0.words.isEmpty }
        newFieldName = Self.freeName(in: design.data)
        let real = shown ?? design.data.records.first
        person = real ?? design.data.exampleRecord(context: context)
        personName = real.map { person in
            let title = design.data.title(of: person, context: context)
            return title.count > 40 ? title.prefix(39) + "…" : title
        }
    }

    /// "Card Number", or that with a number after it when there's a field called that.
    private static func freeName(in data: BadgeData) -> String {
        let name = "Card Number"
        guard data.field(named: name) != nil else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { data.field(named: $0) == nil } ?? name
    }

    // MARK: The number

    /// The fields a number can go in.
    var numberFields: [DataField] {
        data.fields.filter { field in
            if field.kind == .text { return true }
            // One chosen before its kind was changed stays in view, with what's wrong with it.
            if case .field(field.id) = numberPlace { return true }
            return false
        }
    }

    /// What keeps the number from going where it's to go.
    var numberProblem: String? {
        switch numberPlace {
        case .nowhere: return nil
        case let .field(id):
            guard let field = data.field(id: id), !field.kind.isTyped else { return nil }
            return "“\(field.name)” is filled in by itself, so it can’t keep the number. Choose another, or a new one."
        case .new:
            guard FieldTokens.isValidName(newFieldName) else { return newFieldName.allSatisfy(\.isWhitespace) ? "Give the new field a name." : "A field’s name can’t have { } or | in it." }
            return data.field(named: newFieldName) == nil ? nil : "There’s a field called that already. Choose it in the menu, or give this one another name."
        }
    }

    /// What there is to know about the field chosen.
    var numberNote: String? {
        guard case let .field(id) = numberPlace, let field = data.field(id: id), let source = data.source, source.options.columns.contains(where: { $0.field == id }) else { return nil }
        return "“\(field.name)” is filled in from \(source.fileName) too. Updating from that file writes over the numbers read from cards."
    }

    // MARK: Messages

    func message(_ id: UUID) -> ChipMessage? { messages.first { $0.id == id } }

    func addMessage(_ kind: ChipMessage.Kind) {
        guard messages.count < Self.mostMessages else { return }
        messages.append(ChipMessage(kind: kind))
    }

    func setWords(_ words: String, ofMessage id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].words = String(words.prefix(Self.longest))
    }

    func removeMessage(_ id: UUID) { messages.removeAll { $0.id == id } }

    func canMoveMessage(_ id: UUID, by offset: Int) -> Bool { messages.firstIndex { $0.id == id }.map { messages.indices.contains($0 + offset) } ?? false }

    func moveMessage(_ id: UUID, by offset: Int) {
        guard canMoveMessage(id, by: offset), let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages.swapAt(index, index + offset)
    }

    /// The person's own, as it's written: a link that's typed without its beginning has it.
    func example(ofMessage id: UUID) -> String { shown.messages.first { $0.id == id }.map { $0.address ?? $0.words } ?? "" }

    /// What's wrong with a message, whoever it's for or for the person shown.
    func problems(ofMessage message: ChipMessage) -> [String] {
        guard !message.words.isBlank else { return [] }
        let strays = strays(in: message.words)
        guard strays.isEmpty else { return strays }
        let blanks = blanks(in: message.words)
        guard blanks.isEmpty, message.kind == .link, let theirs = shown.messages.first(where: { $0.id == message.id }) else { return blanks }
        return ChipRecipe(messages: [theirs]).problems.compactMap { if case .badLink = $0 { $0.localizedDescription } else { nil } }
    }

    /// How many bytes the messages take: the most anybody's do once everybody's been looked at, and the person shown's until then.
    var messageBytes: (count: Int, name: String?) {
        let own = shown.messageSize
        guard own > 0 else { return (0, nil) }
        if let report, report.largest > own { return (report.largest, report.largestTitle) }
        return (own, nil)
    }

    // MARK: Sectors

    func addSector() {
        guard sectors.count < Self.mostSectors else { return }
        // After the last one, with the same key, which is likeliest.
        let used = Set(sectors.map(\.sector)), last = sectors.last
        let free = ((last?.sector ?? 0) + 1...ChipRoom.sectors.upperBound + 1).first { !used.contains($0) } ?? 1
        sectors.append(ChipSector(sector: ChipRoom.sectors.contains(free) ? free : (ChipRoom.sectors.first { !used.contains($0) } ?? 1), key: last?.key ?? .factory, isKeyB: last?.isKeyB ?? false))
    }

    func removeSector(_ id: UUID) { sectors.removeAll { $0.id == id } }

    func changeSector(_ id: UUID, _ change: (inout ChipSector) -> Void) {
        guard let index = sectors.firstIndex(where: { $0.id == id }) else { return }
        change(&sectors[index])
        sectors[index].words = String(sectors[index].words.prefix(Self.longest))
        // A block that the sector hasn't got becomes the nearest it has.
        let blocks = ChipRoom.blocks(in: sectors[index].sector)
        sectors[index].block = min(max(sectors[index].block, blocks.lowerBound), blocks.upperBound)
    }

    func example(ofSector id: UUID) -> String { shown.sectors.first { $0.id == id }?.words ?? "" }

    func problems(ofSector sector: ChipSector) -> [String] {
        guard !sector.words.isEmpty else { return [] }
        var problems = strays(in: sector.words)
        if let theirs = shown.sectors.first(where: { $0.id == sector.id }) { problems += ChipRecipe(sectors: [theirs]).problems.map(\.localizedDescription) }
        if overlaps(sector) { problems.append(ChipError.sectorsOverlap(sector.sector).localizedDescription) }
        if let key = missingKey(of: sector) { problems.append("The key “\(key.name)” isn’t on this Mac.") }
        return problems + blanks(in: sector.words)
    }

    /// Whether another entry is written over the same blocks. Going by the person shown, which can be less than somebody else's.
    private func overlaps(_ sector: ChipSector) -> Bool {
        func blocks(_ sector: ChipSector) -> Range<Int> {
            let count = max((max(example(ofSector: sector.id).utf8.count, 1) + 15) / 16, 1)
            return sector.block..<sector.block + count
        }
        return sectors.contains { $0.id != sector.id && !$0.words.isEmpty && $0.sector == sector.sector && blocks($0).overlaps(blocks(sector)) }
    }

    /// The key a sector is opened with that this Mac doesn't have; nil when it has it, or it isn't known yet.
    func missingKey(of sector: ChipSector) -> SectorKey? { missing(sector.key, .sector) }

    private func missing(_ key: ChipSector.Key?, _ kind: SectorKey.Kind) -> SectorKey? {
        guard keys.phase == .ready, case let .kept(id, name) = key else { return nil }
        let key = SectorKey(id: id, name: CodeAnswer.shown(name), kind: kind)
        return keys.has(key) ? nil : key
    }

    /// What a sector's key is called, on this Mac if it's here.
    func name(of key: ChipSector.Key) -> String {
        switch key {
        case .factory: "Factory Key"
        case let .kept(id, name): keys.key(id)?.name ?? CodeAnswer.shown(name)
        }
    }

    // MARK: Files

    func addFile() {
        guard files.count < Self.mostFiles else { return }
        // Beside the last one, with the same keys, which is likeliest. There's no key to begin with: which ones are the organization's to say.
        guard let last = files.last else { return files.append(ChipFile(readKey: .factory)) }
        let used = Set(files.filter { $0.application == last.application }.map(\.file))
        let free = (last.file + 1...ChipFile.files.upperBound + 1).first { !used.contains($0) } ?? 0
        files.append(ChipFile(application: last.application, file: ChipFile.files.contains(free) ? free : ChipFile.files.first { !used.contains($0) } ?? 0,
                              masterKey: last.masterKey, writeKey: last.writeKey, readKey: last.readKey, hasOwnKeys: last.hasOwnKeys))
    }

    func removeFile(_ id: UUID) { files.removeAll { $0.id == id } }

    func changeFile(_ id: UUID, _ change: (inout ChipFile) -> Void) {
        guard let index = files.firstIndex(where: { $0.id == id }) else { return }
        let before = files[index]
        change(&files[index])
        files[index].words = String(files[index].words.prefix(Self.longest))
        // An application has one key of its own, and all its keys are made the same way, so what's chosen for one of its files is for all.
        let file = files[index]
        guard file.masterKey != before.masterKey || file.hasOwnKeys != before.hasOwnKeys else { return }
        for index in files.indices where files[index].application == file.application { (files[index].masterKey, files[index].hasOwnKeys) = (file.masterKey, file.hasOwnKeys) }
    }

    func example(ofFile id: UUID) -> String { shown.files.first { $0.id == id }?.words ?? "" }

    func problems(ofFile file: ChipFile) -> [String] {
        guard !file.words.isEmpty else { return [] }
        var problems = strays(in: file.words)
        if let theirs = shown.files.first(where: { $0.id == file.id }) { problems += ChipRecipe(files: [theirs]).problems.map(\.localizedDescription) }
        // What's wrong with it beside the others.
        problems += ChipRecipe(files: shown.files).problems.filter { problem in
            switch problem {
            case let .filesOverlap(application, number): application == file.application && number == file.file
            case let .keysDiffer(application), let .tooManyKeys(application): application == file.application
            default: false
            }
        }.map(\.localizedDescription)
        problems += missingKeys(of: file).map { "The key “\($0.name)” isn’t on this Mac." } + blanks(in: file.words)
        var seen = Set<String>()
        return problems.filter { seen.insert($0).inserted }
    }

    /// The keys of a file that this Mac doesn't have.
    func missingKeys(of file: ChipFile) -> [SectorKey] {
        var seen = Set<UUID>()
        return [file.masterKey, file.writeKey, file.readKey].compactMap { missing($0, .file) }.filter { seen.insert($0.id).inserted }
    }

    /// Whether a file's keys are others than the badge had for it as the sheet opened, which cards that are written already can have.
    func changesKeys(of file: ChipFile) -> Bool {
        guard let before = original?.files.first(where: { $0.id == file.id }), !file.words.isEmpty else { return false }
        func keys(_ file: ChipFile) -> [ChipFile.Key?] { [file.masterKey, file.writeKey, file.readKey] }
        // Without all of its keys no card can have been written.
        guard !keys(before).contains(.factory) else { return false }
        // A key can have been given another name since.
        func ids(_ file: ChipFile) -> [UUID?] { keys(file).map { if case let .kept(id, _) = $0 { id } else { nil } } }
        return ids(before) != ids(file) || before.hasOwnKeys != file.hasOwnKeys
    }

    /// What one of a file's keys is called; nil means anybody may.
    func name(ofFileKey key: ChipFile.Key?) -> String {
        switch key {
        case nil: "Anybody"
        case .factory: "Choose a Key"
        case let key?: name(of: key)
        }
    }

    /// The application and the file in the other way of writing numbers, when that's another.
    func otherNumbers(of file: ChipFile) -> String? {
        guard file.application > 9 || file.file > 9 else { return nil }
        let other = numbering.other
        return "In \(other.title.lowercased()), that’s application \(other.text(for: file.application, digits: 6)) and file \(other.text(for: file.file, digits: 2))."
    }

    /// What the doors have to be told about a file once it has its keys: the numbers those have on the card, and how it's read.
    func doorWords(for file: ChipFile) -> String? {
        // As the badge will have it: the empty ones aren't kept, and their keys have no numbers.
        let kept = ChipRecipe(files: files.filter { !$0.words.isBlank })
        guard let application = kept.applications.first(where: { $0.number == file.application }), ![file.masterKey, file.writeKey, file.readKey].contains(.factory),
              let writer = application.number(of: file.writeKey) else { return nil }
        let reader = file.readKey.map { application.number(of: $0) ?? 0 }
        return "For your doors: AES keys. Key 0 changes the application, key \(writer) writes this file, and "
            + (reader.map { "key \($0) reads it, encrypted." } ?? "any reader can read it with no key at all.")
    }

    /// Whether there are files and anything else that's written, which no one card takes.
    var mixesFiles: Bool { files.contains { !$0.words.isEmpty } && (messages.contains { !$0.words.isBlank } || sectors.contains { !$0.words.isEmpty }) }

    /// Whether there are both messages and sectors, which no one card takes.
    var mixesKinds: Bool { messages.contains { !$0.words.isBlank } && sectors.contains { !$0.words.isEmpty } }

    // MARK: What it comes to

    /// The recipe as it's typed, with a number kept in a field that's still to be added.
    private var typed: ChipRecipe {
        let field: FieldID? = switch numberPlace {
        case .nowhere: nil
        case let .field(id): id
        case .new: newField
        }
        return ChipRecipe(numberField: field, numberFormat: numberFormat, messages: messages, sectors: sectors, files: files)
    }

    /// The badge's fields with the one that's still to be added.
    private var fields: BadgeData {
        var data = BadgeData(fields: data.fields)
        if numberPlace == .new, numberProblem == nil { data.fields.append(DataField(id: newField, name: newFieldName.trimmingCharacters(in: .whitespaces))) }
        return data
    }

    /// What's looked at for everybody, and worked out again when it changes.
    struct Subject: Equatable {
        var recipe: ChipRecipe
        var fields: [DataField]
    }

    var subject: Subject { Subject(recipe: typed, fields: fields.fields) }

    /// The recipe with the person's own details in it. A number that isn't read yet is an example.
    var shown: ChipRecipe {
        let subject = subject
        if let made, made.subject == subject { return made.recipe }
        let people = ChipPeople(subject.recipe, data: BadgeData(fields: subject.fields), context: context)
        let recipe = people.recipe(for: people.withNumber(person))
        made = (subject, recipe)
        return recipe
    }

    @ObservationIgnored private var made: (subject: Subject, recipe: ChipRecipe)?

    /// The recipe as the badge keeps it: with nothing empty in it, and nil when there's nothing at all.
    var result: ChipRecipe? {
        var recipe = typed
        recipe.messages.removeAll { $0.words.isBlank }
        recipe.sectors.removeAll { $0.words.isBlank }
        recipe.files.removeAll { $0.words.isBlank }
        // The badge says what a key's called to whoever hasn't got it.
        func named(_ key: ChipSector.Key) -> ChipSector.Key {
            if case let .kept(id, _) = key, let kept = keys.key(id) { .kept(id, name: kept.name) } else { key }
        }
        for index in recipe.sectors.indices { recipe.sectors[index].key = named(recipe.sectors[index].key) }
        for index in recipe.files.indices {
            recipe.files[index].masterKey = named(recipe.files[index].masterKey)
            recipe.files[index].writeKey = named(recipe.files[index].writeKey)
            recipe.files[index].readKey = recipe.files[index].readKey.map(named)
        }
        return recipe.isEmpty ? nil : recipe
    }

    /// Whether Done can put it in the badge as it is.
    var canApply: Bool { numberProblem == nil }

    /// What the change is called in the Edit menu.
    var actionName: String { original == nil ? "Set Up Smart Card" : result == nil ? "Remove Smart Card" : "Change Smart Card" }

    /// Puts the recipe in the badge, and the new field when there's one.
    func apply(to design: inout BadgeDesign) {
        guard canApply else { return }
        design.chip = result
        guard numberPlace == .new else { return }
        design.data.fields.append(DataField(id: newField, name: newFieldName.trimmingCharacters(in: .whitespaces)))
    }

    /// Looks at every record, a moment after the typing pauses, away from the main thread.
    func check(_ subject: Subject) async {
        let people = ChipPeople(subject.recipe, data: BadgeData(fields: subject.fields), context: context)
        guard !data.records.isEmpty, people.usesFields else {
            report = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let data = data
        let work = Task.detached(priority: .userInitiated) { ChipReport(people, records: data.records, data: data) { Task.isCancelled } }
        let made = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if !Task.isCancelled { report = made }
    }

    // MARK: Fields in the words

    /// Names in braces that aren't fields, and fields with nothing to write.
    private func strays(in words: String) -> [String] {
        let data = fields
        for token in FieldTokens.tokens(in: words) {
            guard let field = data.field(named: token.name) else { return ["There’s no field called “\(token.name)”."] }
            if field.kind == .picture { return ["“\(field.name)” is a picture, so nothing is written for it."] }
        }
        return []
    }

    /// The person's fields with nothing in them.
    private func blanks(in words: String) -> [String] {
        guard let personName else { return [] }
        let data = fields, numberField = typed.numberField
        var seen = Set<FieldID>()
        return FieldTokens.tokens(in: words).compactMap { token in
            guard let field = data.field(named: token.name), field.kind != .picture, field.id != numberField, seen.insert(field.id).inserted,
                  data.barcodeValue(FieldTokens.token(for: field), for: person, context: context).isEmpty else { return nil }
            return "\(personName)’s \(field.name) is empty."
        }
    }

    /// The fields an Insert Field menu offers, with the new one.
    var insertChoices: [InsertFieldChoice] { StripeFields.choices(for: fields, context: context) }
}
