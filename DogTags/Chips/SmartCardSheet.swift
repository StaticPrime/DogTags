import AppKit
import DogTagsKit
import SwiftUI

/// Card ▸ Smart Card…: which field gets each chip's number, what a phone held to the card is told, and, tucked away, the sectors and files that
/// some door readers use, with what each comes to for the person on the card.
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
                    files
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
        .task(id: model.showsSectors || model.showsFiles) { if model.showsSectors || model.showsFiles { await model.keys.load() } }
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
        // Links and text along with sectors or files are said to be too much under both.
        if let first = report.firstFailure, first.trouble != .messagesAndSectors, first.trouble != .filesAndOthers, report.failures > 1 || first.record != model.person.id {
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
                    refusal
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

    /// That the Keychain said no.
    @ViewBuilder private var refusal: some View {
        if case let .refused(problem) = model.keys.phase {
            HStack(alignment: .firstTextBaseline) {
                FieldNote(problem.localizedDescription, isProblem: true)
                Button("Try Again") { Task { await model.keys.load() } }.controlSize(.small)
            }
        }
    }

    // MARK: Files

    private var files: some View {
        DisclosureGroup(isExpanded: $model.showsFiles) {
            VStack(alignment: .leading, spacing: 12) {
                FieldNote("Newer door readers can look for something of their own in a file on a MIFARE DESFire card (EV1 or later), which only your organization’s keys open. "
                    + "Agree with whoever looks after them on the application, the file and the keys.")
                refusal
                if model.files.contains(where: { !FieldTokens.tokens(in: $0.words).isEmpty }) {
                    FieldNote("Where somebody has nothing to write in a file, what’s there on a used card stays.")
                }
                if !model.files.isEmpty {
                    Picker("Application and file numbers:", selection: $model.numbering) { ForEach(FileNumbering.allCases, id: \.self) { Text($0.title).tag($0) } }
                        .fixedSize()
                        .help("How your door system writes them")
                }
                ForEach(model.files) { file in
                    ChipFileRow(model: model, file: file, window: window)
                    if file.id != model.files.last?.id { Divider() }
                }
                Button("Add File") { model.addFile() }.disabled(model.files.count >= SmartCardSheetModel.mostFiles)
                if model.mixesFiles { FieldNote(ChipError.filesAndOthers.localizedDescription, isProblem: true) }
                if !model.files.isEmpty {
                    FieldNote("Keep all of these keys written down somewhere safe. Without the one that changes an application, nobody can ever change it, and only whoever has the card’s own key can take it off. DogTags can’t get a lost key back, and neither can anybody else.")
                    FieldNote("DogTags leaves the card’s own key as it came. Most new cards have one everybody knows, so anybody with a card writer can erase them, though not read or change what your keys protect.")
                    FieldNote("\(ChipWords.privately) With “Give each card keys of its own”, that gives away one card and no others.")
                    FieldNote(ChipWords.untriedFiles)
                }
            }
            .padding(.top, 8)
            .padding(.leading, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text("Files of MIFARE DESFire cards").fontWeight(.semibold)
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
            ForEach(model.problems(ofSector: sector), id: \.self) { ChipProblem(words: $0, missing: [model.missingKey(of: sector)].compactMap(\.self), keys: model.keys, window: window) }
        }
    }

    private var key: some View {
        CardKeyMenu(keys: model.keys, kind: .sector, title: "Key for sector \(sector.sector)", name: model.name(of: sector.key), first: .factory, firstName: "Factory Key",
                    key: Binding(get: { sector.key }, set: { new in model.changeSector(sector.id) { $0.key = new ?? .factory } }), window: window)
            .frame(maxWidth: 150)
            .fixedSize(horizontal: true, vertical: false)
            .help("New cards all come with the same key, which everybody knows")
    }
}

/// One file: where, what goes in it, and the keys that go with it.
private struct ChipFileRow: View {
    @Bindable var model: SmartCardSheetModel
    let file: ChipFile
    let window: NSWindow?

    private var number: String { model.numbering.text(for: file.file, digits: 1) }

    var body: some View {
        let id = file.id
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("Application").accessibilityHidden(true)
                FileNumberField(title: "Application", value: file.application, range: ChipFile.applications, numbering: model.numbering, digits: 6, width: 82) { new in model.changeFile(id) { $0.application = new } }
                Text("file").accessibilityHidden(true)
                FileNumberField(title: "File", value: file.file, range: ChipFile.files, numbering: model.numbering, digits: 1, width: 40) { new in model.changeFile(id) { $0.file = new } }
                if let other = model.otherNumbers(of: file) { Text(other).font(.callout).foregroundStyle(.secondary).padding(.leading, 6) }
            }
            HStack(spacing: 8) {
                ChipWordsField(title: "What goes in file \(number)", prompt: "{ID Number}", choices: model.insertChoices,
                               words: Binding(get: { model.files.first { $0.id == id }?.words ?? "" }, set: { new in model.changeFile(id) { $0.words = new } }))
                Button { model.removeFile(id) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove File \(number)")
                    .help("Take this file out")
            }
            HStack(alignment: .top, spacing: 14) {
                key("Changes the application", "Key that changes the application of file \(number)", file.masterKey,
                    "The application’s own key, number 0. Whoever has it can change everything in the application") { file, key in file.masterKey = key ?? .factory }
                key("Writes the file", "Key that writes file \(number)", file.writeKey, "DogTags writes the file with it") { file, key in file.writeKey = key ?? .factory }
                key("Reads the file", "Key that reads file \(number)", file.readKey, "The one your doors need", offersAnybody: true) { file, key in file.readKey = key }
            }
            Toggle("Give each card keys of its own", isOn: Binding(get: { file.hasOwnKeys }, set: { new in model.changeFile(id) { $0.hasOwnKeys = new } }))
                .help("Works out other keys for each card, from these and the card’s number")
            if !file.hasOwnKeys {
                FieldNote("Then the keys of one card, if somebody gets hold of them, open no other. Choose it for a new door system, if that can work out each card’s keys.")
            } else {
                FieldNote("The keys of one card, if somebody gets hold of them, open no other. Your doors have to work out each card’s keys the same way: AN10922 with AES-128, from the card’s number and then the application’s, whose last byte comes first.")
            }
            if !file.words.isEmpty {
                let words = model.example(ofFile: id), count = words.utf8.count
                ChipExample(name: model.personName, words: words)
                FieldNote("\(count == 1 ? "1 byte" : "\(count.formatted()) bytes"), in a file of \(ChipFile.size(for: count).formatted()) with zeros after them.\(model.doorWords(for: file).map { " \($0)" } ?? "")")
            }
            if model.changesKeys(of: file) {
                FieldNote("Cards that are written already keep the keys they have, and DogTags can’t give them new ones. The keys chosen now are for new cards.")
            }
            ForEach(model.problems(ofFile: file), id: \.self) { ChipProblem(words: $0, missing: model.missingKeys(of: file), keys: model.keys, window: window) }
        }
    }

    private func key(_ label: String, _ title: String, _ key: ChipFile.Key?, _ help: String, offersAnybody: Bool = false, set: @escaping (inout ChipFile, ChipFile.Key?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.callout).accessibilityHidden(true)
            CardKeyMenu(keys: model.keys, kind: .file, title: title, name: model.name(ofFileKey: key), first: nil, firstName: offersAnybody ? "Anybody" : nil,
                        key: Binding(get: { key }, set: { new in model.changeFile(file.id) { set(&$0, new) } }), window: window)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(help)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Something wrong with a sector or a file, and a way to add the key when that's what is missing.
private struct ChipProblem: View {
    let words: String
    let missing: [SectorKey]
    let keys: SectorKeys
    let window: NSWindow?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            FieldNote(words, isProblem: true)
            // One that's here for another kind of card can't be added as this one too.
            if words.contains("isn’t on this Mac"), let key = missing.first(where: { words.contains("“\($0.name)”") }), keys.key(key.id) == nil {
                Button("Add It…") { if let window { SectorKeySheets(keys: keys).add(key, on: window) } }.controlSize(.small)
            }
        }
    }
}

/// Chooses one of the keys on this Mac that are for a kind of card, or adds one.
private struct CardKeyMenu: View {
    let keys: SectorKeys
    let kind: SectorKey.Kind
    /// What it's for, as it's read out before its name.
    let title: String
    let name: String
    /// What can be chosen besides, before the keys: it's offered when it has a name.
    let first: ChipSector.Key?
    let firstName: String?
    @Binding var key: ChipSector.Key?
    let window: NSWindow?

    var body: some View {
        Menu {
            Picker("Key", selection: $key) {
                if let firstName { Text(firstName).tag(first) }
                ForEach(keys.keys(kind)) { Text($0.name).tag(tag($0)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("New Key…") { if let window { SectorKeySheets(keys: keys).add(for: kind, on: window) { key = .kept($0.id, name: $0.name) } } }
            Button("Manage Keys…") { if let window { SectorKeySheets(keys: keys).manage(on: window) } }.disabled(keys.keys.isEmpty)
        } label: {
            Text(name)
        }
        .menuStyle(.button)
        .disabled(keys.phase == .loading)
        .accessibilityLabel("\(title): \(name)")
    }

    /// The key as it's chosen now, whatever the badge calls it.
    private func tag(_ kept: SectorKey) -> ChipSector.Key? {
        if case let .kept(id, _) = key, id == kept.id { key } else { .kept(kept.id, name: kept.name) }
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
