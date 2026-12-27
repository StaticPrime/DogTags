import AppKit
import DogTagsKit
import SwiftUI

/// What's asked about card keys, in sheets on whichever sheet or window needs one.
struct SectorKeySheets {
    let keys: SectorKeys

    /// Asks for a key and what to call it. `known` is one that a badge asks for and this Mac doesn't have: it keeps its name and its place.
    func add(_ known: SectorKey? = nil, for kind: SectorKey.Kind = .sector, on window: NSWindow, added: @escaping (SectorKey) -> Void = { _ in }) {
        guard window.attachedSheet == nil else { return }
        let model = NewSectorKeyModel(keys: keys, known: known, kind: kind)
        PhotoSheet.present(on: window, title: known == nil ? "New Card Key" : "Add Card Key", cleanUp: { model.forget() }) { close in
            NewSectorKeySheet(model: model) { key in
                close()
                if let key { added(key) }
            }
        }
        .window.isRestorable = false
    }

    /// Lists the keys, to delete those that aren't used any more.
    func manage(on window: NSWindow) {
        guard window.attachedSheet == nil else { return }
        PhotoSheet.present(on: window, title: "Card Keys") { close in SectorKeysList(keys: keys, close: close) }.window.isRestorable = false
    }
}

@Observable
final class NewSectorKeyModel {
    let keys: SectorKeys
    let known: SectorKey?
    let kind: SectorKey.Kind
    var name: String
    /// What's typed of the key, which goes as soon as the sheet does.
    var digits = "" { didSet { if digits.count > longest { digits = String(digits.prefix(longest)) } } }
    var showsDigits = false
    /// A new key that was made here, and is shown until the sheet goes; nil for one that's typed.
    private(set) var made: SectorSecret?
    /// Whether the person says they have the new key on paper.
    var isWrittenDown = false
    private(set) var isBusy = false
    private(set) var problem: String?

    init(keys: SectorKeys, known: SectorKey? = nil, kind: SectorKey.Kind = .sector) {
        self.keys = keys
        self.known = known
        self.kind = known?.kind ?? kind
        name = known.map { CodeAnswer.shown($0.name) } ?? ""
    }

    /// How many digits a key has, and the most that's kept of what's typed, with what people put between them.
    var count: Int { kind.length * 2 }
    private var longest: Int { count * 3 + 4 }

    private var secret: SectorSecret? { made ?? SectorSecret(digits: digits, for: kind) }
    /// Whether everybody knows it. Files are never written with one like that, and some sectors have it all the same.
    private var isOpenToAll: Bool { secret?.isFactory == true }
    var canAdd: Bool {
        !isBusy && SectorKeys.tidy(name) != nil && secret != nil && !(isOpenToAll && kind == .file) && (made == nil || isWrittenDown) && !keys.isTaken(name, besides: known?.id)
    }

    /// Whether DogTags can make the key up. One a badge has already is on people's cards, so it's not to be another.
    var canMake: Bool { kind == .file && known == nil }

    func makeKey() {
        guard canMake, !isBusy else { return }
        (made, isWrittenDown, digits) = (.random(), false, "")
    }

    func typeInstead() { (made, isWrittenDown) = (nil, false) }

    /// What's missing, or odd, about what's typed so far.
    var note: (words: String, isProblem: Bool) {
        let typed = SectorSecret.digits(in: digits)
        if keys.isTaken(name, besides: known?.id) { return ("There’s a key called that already. Give this one another name.", true) }
        if made != nil { return ("Write it down now, for your door system and for yourself. DogTags never shows it again.", false) }
        if typed.contains(where: { !$0.isASCII || !$0.isHexDigit }) { return ("A key has only the digits 0 to 9 and the letters A to F.", true) }
        if typed.count > count { return ("That’s \(typed.count) digits, and a key has \(count).", true) }
        if isOpenToAll {
            return (kind == .sector ? "This is the key new cards come with, which everybody knows. Anybody can open a sector that has it."
                : "This is the key new cards come with, which everybody knows. Choose another.", true)
        }
        return typed.isEmpty || typed.count == count ? ("Whoever looks after your readers has the key.", false) : ("\(typed.count) of \(count)", false)
    }

    /// The key, once it's kept.
    func add() async -> SectorKey? {
        guard canAdd, let secret else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            return try await keys.add(secret, named: name, id: known?.id ?? UUID())
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    func forget() { (digits, made) = ("", nil) }
}

struct NewSectorKeySheet: View {
    @Bindable var model: NewSectorKeyModel
    /// Told the key that was added, or nil.
    let finish: (SectorKey?) -> Void
    private enum Field { case name, digits }
    @FocusState private var focused: Field?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.known.map { "Add “\(CodeAnswer.shown($0.name))”" } ?? "New Card Key").font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text("\(model.kind == .sector ? "A card key opens a sector of a MIFARE Classic card" : "This key is for files on MIFARE DESFire cards"): \(model.count) digits, 0 to 9 and A to F.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Name:").gridColumnAlignment(.trailing)
                    TextField("Name", text: $model.name, prompt: Text("Front Door")).labelsHidden().focused($focused, equals: .name)
                }
                if let made = model.made {
                    GridRow {
                        Text("Key:")
                        // Never cut short: it's what gets written down.
                        Text(made.writtenOut).font(.body.monospaced()).textSelection(.enabled).fixedSize().accessibilityLabel("The new key: \(made.writtenOut)")
                    }
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        HStack {
                            Toggle("I’ve written it down", isOn: $model.isWrittenDown)
                            Spacer()
                            Button("Type a Key Instead") { model.typeInstead() }.controlSize(.small)
                        }
                    }
                } else {
                    GridRow {
                        Text("Key:")
                        Group {
                            if model.showsDigits {
                                TextField("Key", text: $model.digits).autocorrectionDisabled()
                            } else {
                                SecureField("Key", text: $model.digits)
                            }
                        }
                        .labelsHidden()
                        .font(.body.monospaced())
                        .focused($focused, equals: .digits)
                    }
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        HStack {
                            Toggle("Show the key", isOn: $model.showsDigits)
                            if model.canMake {
                                Spacer()
                                Button("Make a New Key") { model.makeKey() }.controlSize(.small).help("Makes up a key nobody can guess, for new cards and a door system that doesn’t have one yet")
                            }
                        }
                    }
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(model.isBusy)
            // Room for the longest, so the sheet doesn't jump as it's typed.
            FieldNote(model.note.words, isProblem: model.note.isProblem).frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            Label(model.keys.isTemporary ? "It’s kept until DogTags quits."
                : "It’s kept in this Mac’s Keychain, never in the badge. DogTags doesn’t back it up, so keep it written down somewhere safe."
                    + (model.kind == .file ? " If it’s lost, nobody can get it back, and DogTags can’t write to the cards that have it any more." : ""), systemImage: "lock")
                .fixedSize(horizontal: false, vertical: true)
            if let problem = model.problem { PhotoProblemText(message: problem) }
            HStack {
                if model.isBusy { ProgressView().controlSize(.small).accessibilityLabel("Keeping the key") }
                Spacer()
                Button("Cancel") { finish(nil) }.keyboardShortcut(.cancelAction).disabled(model.isBusy)
                Button("Add Key") { Task { if let key = await model.add() { finish(key) } } }.keyboardShortcut(.defaultAction).disabled(!model.canAdd)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { focused = model.known == nil ? .name : .digits }
    }
}

/// The card keys on this Mac, by name.
struct SectorKeysList: View {
    let keys: SectorKeys
    let close: () -> Void
    @State private var chosen: UUID?
    @State private var isAsking = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Card Keys").font(.headline).accessibilityAddTraits(.isHeader)
            List(keys.keys, selection: $chosen) { key in
                HStack {
                    Label(key.name, systemImage: "key").lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 12)
                    Text(key.kind.cards).foregroundStyle(.secondary).fixedSize()
                }
                .accessibilityElement(children: .combine)
                .tag(key.id)
            }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .border(.separator)
                .onDeleteCommand { isAsking = chosen != nil }
                .overlay { if keys.keys.isEmpty { Text("No Card Keys").foregroundStyle(.secondary) } }
            FieldNote(keys.isTemporary ? "These are kept until DogTags quits." : "They’re in this Mac’s Keychain. DogTags doesn’t back them up.")
            if let problem { PhotoProblemText(message: problem) }
            HStack {
                Button("Delete…") { isAsking = true }.disabled(chosen == nil)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
                    // Esc closes it too, as it does every sheet.
                    .background { Button("Done", action: close).keyboardShortcut(.cancelAction).focusable(false).opacity(0).accessibilityHidden(true) }
            }
        }
        .padding(20)
        .frame(width: 400, height: 320)
        .confirmationDialog("Delete “\(chosen.flatMap(keys.key)?.name ?? "")”?", isPresented: $isAsking) {
            Button("Delete Key", role: .destructive) {
                guard let id = chosen else { return }
                Task {
                    do {
                        try await keys.delete(id)
                        (chosen, problem) = (nil, nil)
                    } catch { problem = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Badges that use it can’t write their cards on this Mac until it’s typed in again. DogTags has no copy."
                + " If nobody else has it, it’s gone for good\(chosen.flatMap(keys.key)?.kind == .file ? ", and DogTags can’t write to the cards that have it any more" : "").")
        }
    }
}
