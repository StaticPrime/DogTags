import AppKit
import DogTagsKit
import SwiftUI

/// Card ▸ Smart Card…: which field gets each chip's number, what a phone held to the card is told, and, tucked away, the sectors that some door
/// readers use, with what each comes to for the person on the card.
struct SmartCardSheet: View {
    @Bindable var model: SmartCardSheetModel
    let height: CGFloat
    let done: () -> Void
    let remove: () -> Void
    let cancel: () -> Void
    @State private var window: NSWindow?

    static let width: CGFloat = 640
    /// As tall as the smallest window has room for, and no taller than there's use for.
    static let heights: ClosedRange<CGFloat> = 424...620

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Smart Card").font(.headline).accessibilityAddTraits(.isHeader)
                Text("What’s read from the chip in each card, and written to it. Fields in braces, like {ID Number}, are each person’s own.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 14, trailing: 20))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    number
                    messages
                    sectors
                }
                .padding(EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                FieldNote("Nothing goes on a card until you choose Encode Smart Cards in the File menu, with a card reader plugged in.")
                HStack {
                    if model.original != nil {
                        Button("Remove", role: .destructive, action: remove).help("Takes all of this out of the badge. Cards that are written stay as they are.")
                            .accessibilityLabel("Remove Smart Card Data")
                    }
                    Spacer()
                    Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                    Button("Done", action: done).keyboardShortcut(.defaultAction).disabled(!model.canApply)
                }
            }
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 20, trailing: 20))
        }
        .frame(width: Self.width, height: height)
        .background(WindowReader { window = $0 })
        .task(id: model.subject) { await model.check(model.subject) }
        .task(id: model.showsSectors) { if model.showsSectors { await model.keys.load() } }
    }

    // MARK: The number

    private var number: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The chip’s own number").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Keep it in:").gridColumnAlignment(.trailing)
                    HStack {
                        Picker("Keep it in", selection: $model.numberPlace) {
                            Text("Nowhere").tag(SmartCardSheetModel.NumberPlace.nowhere)
                            Divider()
                            ForEach(model.numberFields) { Text($0.name).tag(SmartCardSheetModel.NumberPlace.field($0.id)) }
                            Divider()
                            Text("A New Field").tag(SmartCardSheetModel.NumberPlace.new)
                        }
                        .labelsHidden()
                        .fixedSize()
                        if model.numberPlace == .new {
                            TextField("New field’s name", text: $model.newFieldName).labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                        }
                    }
                }
                if model.numberPlace != .nowhere {
                    GridRow {
                        Text("Written as:")
                        Picker("Written as", selection: $model.numberFormat) {
                            ForEach(ChipNumberFormat.allCases, id: \.self) { Text("\($0.title) (\($0.example))").tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            if let problem = model.numberProblem { FieldNote(problem, isProblem: true) }
            if let note = model.numberNote { FieldNote(note) }
            FieldNote(model.numberPlace == .nowhere ? "Every chip is made with a number, which most door systems know a card by. Keep it in a field to have it in each person’s record as their card is read."
                : "Door systems write the number in different ways. Read one card that works already, and choose the way that matches.")
        }
    }

    // MARK: Phones

    private var messages: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("For a phone held to the card").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            ForEach(model.messages) { message in ChipMessageRow(model: model, message: message) }
            HStack {
                Button("Add Link") { model.addMessage(.link) }.help("Something for the phone to open: a web page, a phone number to call, or an email address")
                Button("Add Text") { model.addMessage(.text) }.help("Words for the phone to show")
            }
            .disabled(model.messages.count >= SmartCardSheetModel.mostMessages)
            let bytes = model.messageBytes
            if bytes.count > 0 {
                FieldNote((bytes.name.map { "\($0)’s takes the most room: " } ?? "This takes ") + "\(bytes.count.formatted()) bytes. " + ChipWords.fits(bytes.count),
                          isProblem: bytes.count > ChipRoom.most)
                ForEach(everyone, id: \.self) { FieldNote($0, isProblem: true) }
                FieldNote("Anybody who holds a phone to the card can read this, and can change it: DogTags doesn’t lock chips. Most phones open only the first link.")
                FieldNote("A blank \(ChipKind.ultralight.title) card is set up for messages the first time, for good.\(usesFields ? " Where somebody has nothing to write at all, what’s on a used card stays." : "")")
            }
        }
    }

    /// What's wrong for others than the person shown.
    private var everyone: [String] {
        guard let report = model.report else { return [] }
        var notes: [String] = []
        // Links and text along with sectors are said to be too much under both.
        if let first = report.firstFailure, first.trouble != .messagesAndSectors, report.failures > 1 || first.record != model.person.id {
            notes.append("It can’t be written for \(report.failures == report.count ? "any of the" : "\(report.failures.formatted()) of") \(report.count.formatted()) records. \(first.title): \(first.trouble.localizedDescription)")
        }
        if report.blanks > 1 { notes.append("Part of it is empty for \(report.blanks.formatted()) of \(report.count.formatted()) records.") }
        return notes
    }

    private var usesFields: Bool { model.messages.contains { !FieldTokens.tokens(in: $0.words).isEmpty } }

    // MARK: Sectors

    private var sectors: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup(isExpanded: $model.showsSectors) {
                VStack(alignment: .leading, spacing: 12) {
                    FieldNote("Older door readers can look for something of their own in a sector of a MIFARE Classic card. Whoever looks after them knows which sector, and its key.")
                    if case let .refused(problem) = model.keys.phase {
                        HStack(alignment: .firstTextBaseline) {
                            FieldNote(problem.localizedDescription, isProblem: true)
                            Button("Try Again") { Task { await model.keys.load() } }.controlSize(.small)
                        }
                    }
                    if model.sectors.contains(where: { !FieldTokens.tokens(in: $0.words).isEmpty }) {
                        FieldNote("Where somebody has nothing to write in a sector, what’s there on a used card stays.")
                    }
                    ForEach(model.sectors) { sector in ChipSectorRow(model: model, sector: sector, window: window) }
                    Button("Add Sector") { model.addSector() }.disabled(model.sectors.count >= SmartCardSheetModel.mostSectors)
                    if model.mixesKinds {
                        FieldNote(ChipError.messagesAndSectors.localizedDescription, isProblem: true)
                    }
                }
                .padding(.top, 8)
                .padding(.leading, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text("Sectors of MIFARE Classic cards").fontWeight(.semibold)
            }
        }
    }
}

/// One thing a phone is told.
private struct ChipMessageRow: View {
    @Bindable var model: SmartCardSheetModel
    let message: ChipMessage

    var body: some View {
        let title = message.kind == .link ? "Link" : "Text", id = message.id
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(title).frame(width: 34, alignment: .leading).accessibilityHidden(true)
                ChipWordsField(title: title, prompt: message.kind == .link ? "https://example.com/{ID Number}" : "If found, call 555 0100", choices: model.insertChoices,
                               words: Binding(get: { model.message(id)?.words ?? "" }, set: { model.setWords($0, ofMessage: id) }))
                Menu {
                    Button("Move Up") { model.moveMessage(id, by: -1) }.disabled(!model.canMoveMessage(id, by: -1))
                    Button("Move Down") { model.moveMessage(id, by: 1) }.disabled(!model.canMoveMessage(id, by: 1))
                    Divider()
                    Button("Remove") { model.removeMessage(id) }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("More for \(title)")
            }
            Group {
                // As it's written, when that isn't how it's typed.
                if case let words = model.example(ofMessage: id), !message.words.isBlank, words != message.words { ChipExample(name: FieldTokens.tokens(in: message.words).isEmpty ? "Written as" : model.personName, words: words) }
                ForEach(model.problems(ofMessage: message), id: \.self) { FieldNote($0, isProblem: true) }
            }
            .padding(.leading, 42)
        }
    }
}

/// One sector: where, with which key, and what goes in it.
private struct ChipSectorRow: View {
    @Bindable var model: SmartCardSheetModel
    let sector: ChipSector
    let window: NSWindow?

    var body: some View {
        let id = sector.id, blocks = ChipRoom.blocks(in: sector.sector)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Sector").accessibilityHidden(true)
                WholeNumberField(title: "Sector", value: Binding(get: { sector.sector }, set: { new in model.changeSector(id) { $0.sector = new } }), range: ChipRoom.sectors, width: 34)
                Text("from block").accessibilityHidden(true)
                WholeNumberField(title: "Block", value: Binding(get: { sector.block }, set: { new in model.changeSector(id) { $0.block = new } }), range: blocks, width: 34)
                Text("opened with").accessibilityHidden(true)
                key
                Picker("Which of the sector’s keys", selection: Binding(get: { sector.isKeyB }, set: { new in model.changeSector(id) { $0.isKeyB = new } })) {
                    Text("as Key A").tag(false)
                    Text("as Key B").tag(true)
                }
                .labelsHidden()
                .fixedSize()
                .help("A sector has two keys. Unless you’re told otherwise, it’s A.")
            }
            HStack(spacing: 8) {
                ChipWordsField(title: "What goes in sector \(sector.sector)", prompt: "{ID Number}", choices: model.insertChoices,
                               words: Binding(get: { model.sectors.first { $0.id == id }?.words ?? "" }, set: { new in model.changeSector(id) { $0.words = new } }))
                Button { model.removeSector(id) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove Sector \(sector.sector)")
                    .help("Take this sector out")
            }
            if !sector.words.isEmpty {
                ChipExample(name: model.personName, words: model.example(ofSector: id))
                FieldNote("\(model.example(ofSector: id).utf8.count.formatted()) of \(ChipRoom.bytes(from: sector.block, in: sector.sector).formatted()) bytes."
                    + (sector.sector >= ChipRoom.firstLargeSector ? " Only cards with 4K have sector \(sector.sector)." : ""))
            }
            ForEach(model.problems(ofSector: sector), id: \.self) { problem in
                HStack(alignment: .firstTextBaseline) {
                    FieldNote(problem, isProblem: true)
                    if let missing = model.missingKey(of: sector), problem.contains("isn’t on this Mac") {
                        Button("Add It…") { if let window { SectorKeySheets(keys: model.keys).add(missing, on: window) } }.controlSize(.small)
                    }
                }
            }
        }
    }

    private var key: some View {
        Menu {
            Picker("Key", selection: Binding(get: { sector.key }, set: { new in model.changeSector(sector.id) { $0.key = new } })) {
                Text("Factory Key").tag(ChipSector.Key.factory)
                ForEach(model.keys.keys) { Text($0.name).tag(tag($0)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("New Key…") {
                guard let window else { return }
                SectorKeySheets(keys: model.keys).add(on: window) { key in model.changeSector(sector.id) { $0.key = .kept(key.id, name: key.name) } }
            }
            Button("Manage Keys…") { if let window { SectorKeySheets(keys: model.keys).manage(on: window) } }.disabled(model.keys.keys.isEmpty)
        } label: {
            Text(model.name(of: sector.key))
        }
        .menuStyle(.button)
        .frame(maxWidth: 150)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(model.keys.phase == .loading)
        .accessibilityLabel("Key for sector \(sector.sector): \(model.name(of: sector.key))")
        .help("New cards all come with the same key, which everybody knows")
    }

    /// The key as this sector has it, whatever the badge calls it.
    private func tag(_ key: SectorKey) -> ChipSector.Key {
        if case let .kept(id, _) = sector.key, id == key.id { sector.key } else { .kept(key.id, name: key.name) }
    }
}

/// What a person's card gets, under what it's made from.
private struct ChipExample: View {
    let name: String?
    let words: String

    var body: some View {
        (Text("\(name ?? "For example"): ").foregroundStyle(.secondary) + Text(words.isEmpty ? "nothing" : words))
            .font(.callout)
            .lineLimit(2)
            .truncationMode(.middle)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Words with fields in them, and the menu that puts one in.
private struct ChipWordsField: View {
    let title: String
    let prompt: String
    let choices: [InsertFieldChoice]
    @Binding var words: String
    @FocusState private var isFocused: Bool
    @State private var typing = FieldTyping()

    var body: some View {
        HStack(spacing: 8) {
            TextField(title, text: $words, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                // Straight quotes and hyphens stay as they're typed.
                .autocorrectionDisabled()
                .focused($isFocused)
                .accessibilityLabel(title)
            InsertFieldMenu(choices: choices, offersEditing: false) { token in
                guard !isFocused || !typing.insert(token) else { return }
                words += token
            }
            .accessibilityLabel("Insert Field in \(title)")
        }
        .background(WindowReader { typing.window = $0 })
        .onChange(of: isFocused) { _, focused in typing.setActive(focused) }
        .onDisappear { typing.setActive(false) }
    }
}

extension SmartCardSheet {
    /// Shows the sheet on `window`. `apply` is called once the person is done, after the sheet has gone, with `true` to take everything out of
    /// the badge instead.
    @discardableResult
    static func present(on window: NSWindow, model: SmartCardSheetModel, apply: @escaping (_ removes: Bool) -> Void) -> PhotoSheet {
        let height = min(max(window.contentLayoutRect.height, heights.lowerBound), heights.upperBound)
        let sheet = PhotoSheet.present(on: window, title: "Smart Card") { close in
            SmartCardSheet(model: model, height: height, done: {
                guard model.canApply else { return }
                close()
                apply(false)
            }, remove: {
                close()
                apply(true)
            }, cancel: close)
        }
        // macOS keeps nothing of what's typed here for the next time the app opens.
        sheet.window.isRestorable = false
        return sheet
    }
}
