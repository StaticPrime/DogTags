import AppKit
import DogTagsKit
import SwiftUI

/// What's asked about card keys, in sheets on whichever sheet or window needs one.
struct SectorKeySheets {
    let keys: SectorKeys

    /// Asks for a key and what to call it. `known` is one that a badge asks for and this Mac doesn't have: it keeps its name and its place.
    func add(_ known: SectorKey? = nil, on window: NSWindow, added: @escaping (SectorKey) -> Void = { _ in }) {
        guard window.attachedSheet == nil else { return }
        let model = NewSectorKeyModel(keys: keys, known: known)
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
    var name: String
    /// What's typed of the key, which goes as soon as the sheet does.
    var digits = "" { didSet { if digits.count > 40 { digits = String(digits.prefix(40)) } } }
    var showsDigits = false
    private(set) var isBusy = false
    private(set) var problem: String?

    init(keys: SectorKeys, known: SectorKey? = nil) {
        self.keys = keys
        self.known = known
        name = known.map { CodeAnswer.shown($0.name) } ?? ""
    }

    private var secret: SectorSecret? { SectorSecret(digits: digits) }
    var canAdd: Bool { !isBusy && SectorKeys.tidy(name) != nil && secret != nil && !keys.isTaken(name, besides: known?.id) }

    /// What's missing, or odd, about what's typed so far.
    var note: (words: String, isProblem: Bool) {
        let typed = SectorSecret.digits(in: digits)
        if keys.isTaken(name, besides: known?.id) { return ("There’s a key called that already. Give this one another name.", true) }
        if typed.contains(where: { !$0.isASCII || !$0.isHexDigit }) { return ("A key has only the digits 0 to 9 and the letters A to F.", true) }
        if typed.count > 12 { return ("That’s \(typed.count) digits, and a key has 12.", true) }
        if secret == .factory { return ("This is the key new cards come with, which everybody knows. Anybody can open a sector that has it.", true) }
        return typed.isEmpty || typed.count == 12 ? ("Whoever looks after your readers has the key.", false) : ("\(typed.count) of 12", false)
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

    func forget() { digits = "" }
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
                Text("A card key opens a sector of a MIFARE Classic card: 12 digits, 0 to 9 and A to F.").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Name:").gridColumnAlignment(.trailing)
                    TextField("Name", text: $model.name, prompt: Text("Front Door")).labelsHidden().focused($focused, equals: .name)
                }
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
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Toggle("Show the key", isOn: $model.showsDigits)
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(model.isBusy)
            // Room for the longest, so the sheet doesn't jump as it's typed.
            FieldNote(model.note.words, isProblem: model.note.isProblem).frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            Label(model.keys.isTemporary ? "It’s kept until DogTags quits."
                : "It’s kept in this Mac’s Keychain, never in the badge. DogTags doesn’t back it up, so keep it written down somewhere safe.", systemImage: "lock")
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
            List(keys.keys, selection: $chosen) { key in Label(key.name, systemImage: "key").lineLimit(1).truncationMode(.middle).tag(key.id) }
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
            Text("Badges that use it can’t write their cards on this Mac until it’s typed in again. DogTags has no copy.")
        }
    }
}
