import AppKit
import DogTagsKit
import SwiftUI

/// What's asked about signing keys, in sheets on whichever window needs it: the keys' own, a badge's, or the one that checks badges.
/// Each returns once it's over.
struct KeySheets {
    let keys: SigningKeys
    var panels = KeyPanels.system

    // MARK: Making

    /// Asks for a name, makes a key, and says to back it up. `made` is told as soon as there's a key; the reminder can wait on the person.
    func make(on window: NSWindow, reason: String? = nil, made: @escaping (SigningKey) -> Void = { _ in }) async {
        let model = NewKeyModel(keys: keys, reason: reason, onMade: made)
        await sheet(on: window, title: "New Signing Key") { close in NewKeySheet(model: model, close: close) }
        if model.wantsBackup, let key = model.made { await backUp(key.id, on: window) }
    }

    // MARK: Changing

    func rename(_ key: SigningKey, on window: NSWindow) async {
        let model = RenameKeyModel(keys: keys, key: key)
        await sheet(on: window, title: "Rename Key") { close in RenameKeySheet(model: model, close: close) }
    }

    /// Says what stops working, and offers to keep the half that checks codes.
    func delete(_ id: SigningKeyID, on window: NSWindow) async {
        let key = keys.key(id), trouble = keys.trouble(id)
        guard key != nil || trouble != nil else { return }
        let answer = await Self.deleteQuestion(key, trouble: trouble).beginSheetModal(for: window)
        guard answer != .alertFirstButtonReturn else { return }
        // It can come back whole, or be read after all, from another window meanwhile. What was said, and the buttons, don't go for it then.
        guard keys.key(id)?.canSign == key?.canSign else { return await delete(id, on: window) }
        let isWhole = key?.canSign == true
        let keepsHalf = isWhole && answer == .alertSecondButtonReturn
        guard keepsHalf || answer == (isWhole ? .alertThirdButtonReturn : .alertSecondButtonReturn) else { return }
        do {
            try await keys.delete(id, keepingPublicHalf: keepsHalf)
            AccessibilityNotification.Announcement(keepsHalf ? "The key only checks codes now" : "Key deleted").post()
        } catch {
            await tell("The key couldn’t be deleted.", error, on: window)
        }
    }

    static func deleteQuestion(_ key: SigningKey?, trouble: KeyTrouble?) -> NSAlert {
        let alert = NSAlert(), name = key?.name ?? trouble?.name ?? ""
        alert.messageText = name.isEmpty ? "Delete this key?" : "Delete “\(name)”?"
        alert.addButton(withTitle: "Cancel")
        if let key, key.canSign {
            alert.informativeText = "Badges printed with it can’t be checked on this Mac any more, and no more can be made. Unless it’s backed up, nobody can bring it back.\n\n"
                + "To go on checking the badges you’ve printed, keep the half that checks."
            alert.addButton(withTitle: "Keep the Half That Checks")
        } else if key != nil {
            alert.informativeText = "Badges signed with it can’t be checked on this Mac any more, unless you add its file again."
        } else {
            alert.informativeText = "DogTags couldn’t read this key, but it may still be whole. Unless it’s backed up, nobody can bring it back, and badges printed with it can’t be checked on this Mac."
        }
        alert.addButton(withTitle: "Delete Key").hasDestructiveAction = true
        return alert
    }

    // MARK: Files

    /// Saves the half that checks codes, for whoever checks badges.
    func exportPublicKey(_ id: SigningKeyID, on window: NSWindow) async {
        guard let key = keys.key(id) else { return }
        do {
            let data = try KeyFile.data(for: key)
            guard let url = await panels.save(KeyFiles.name(for: key, isBackup: false), .dogTagsKey,
                                              "Send this file to whoever checks your badges. It can check codes but not sign them.", window) else { return }
            try data.write(to: url, options: .atomic)
            AccessibilityNotification.Announcement("Public key exported").post()
        } catch {
            await tell("The key couldn’t be exported.", error, on: window)
        }
    }

    /// Asks for a password twice, locks the key with it, and saves it.
    func backUp(_ id: SigningKeyID, on window: NSWindow) async {
        guard let key = keys.key(id), key.canSign else { return }
        let model = BackUpKeyModel(keys: keys, key: key)
        await sheet(on: window, title: "Back Up Key") { close in BackUpKeySheet(model: model, close: close) }
        guard let data = model.backup, let url = await panels.save(KeyFiles.name(for: key, isBackup: true), .dogTagsKeyBackup,
                                                                    "Keep the backup somewhere other than this Mac.", window) else { return }
        do {
            try data.write(to: url, options: .atomic)
            AccessibilityNotification.Announcement("Key backed up").post()
        } catch {
            await tell("The backup couldn’t be saved.", error, on: window)
        }
    }

    /// Chooses key files and adds them. Returns the last key added, or that was here already.
    @discardableResult
    func add(on window: NSWindow) async -> SigningKey? { await add(await panels.open(window), on: window) }

    /// Adds keys from their files, asking about each.
    @discardableResult
    func add(_ files: [URL], on window: NSWindow) async -> SigningKey? {
        var added: SigningKey?
        for url in files.prefix(KeyFiles.most) {
            do {
                // Before anything is asked: without the keys there's no telling whether it's here already.
                guard await keys.load() else {
                    if case let .refused(error) = keys.phase { throw error }
                    return nil
                }
                // The file can be on a disk that's slow to answer.
                let file = try await Task.detached { try KeyFile(contentsOf: url) }.value
                added = await add(file, on: window) ?? added
            } catch {
                await tell("“\(url.lastPathComponent)” couldn’t be added.", error, on: window)
            }
        }
        return added
    }

    private func add(_ file: KeyFile, on window: NSWindow) async -> SigningKey? {
        if let known = keys.key(file.key.id), known.publicKey == file.key.publicKey {
            // A backup still adds the half that signs.
            let isWhole = if case .backup = file { known.canSign } else { true }
            if isWhole {
                await tell("“\(known.name)” is on this Mac already.", detail: "Its number is \(known.id).", on: window)
                return known
            }
        }
        let model = AddKeyModel(keys: keys, file: file)
        await sheet(on: window, title: "Add Key") { close in AddKeySheet(model: model, close: close) }
        if let added = model.added { AccessibilityNotification.Announcement("\(added.name) added").post() }
        return model.added
    }

    // MARK: Showing them

    private func sheet<Content: View>(on window: NSWindow, title: String, @ViewBuilder content: (_ close: @escaping () -> Void) -> Content) async {
        await withCheckedContinuation { continuation in
            _ = PhotoSheet.present(on: window, title: title, cleanUp: { continuation.resume() }, content: content)
        }
    }

    private func tell(_ message: String, _ error: any Error, on window: NSWindow) async { await tell(message, detail: error.localizedDescription, on: window) }

    private func tell(_ message: String, detail: String, on window: NSWindow) async {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        await alert.beginSheetModal(for: window)
    }
}

// MARK: - New Key

@Observable
final class NewKeyModel {
    let keys: SigningKeys
    /// Why it's asked for, when it isn't from the keys' own window.
    let reason: String?
    var name = ""
    private(set) var made: SigningKey?
    private(set) var isBusy = false
    private(set) var problem: String?
    private(set) var wantsBackup = false
    @ObservationIgnored private let onMade: (SigningKey) -> Void

    init(keys: SigningKeys, reason: String? = nil, onMade: @escaping (SigningKey) -> Void = { _ in }) {
        self.keys = keys
        self.reason = reason
        self.onMade = onMade
    }

    var canMake: Bool { SigningKeys.tidy(name) != nil && !isBusy && made == nil }

    func make() async {
        guard canMake else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let key = try await keys.makeKey(named: name)
            made = key
            problem = nil
            onMade(key)
        } catch {
            problem = error.localizedDescription
        }
    }

    func backUp() { wantsBackup = true }
}

struct NewKeySheet: View {
    @Bindable var model: NewKeyModel
    let close: () -> Void
    @FocusState private var isNaming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let key = model.made {
                KeySheetHeading(title: "“\(key.name)” is ready", key: key)
                Text("Back it up now. If this Mac is lost or erased, so is the key: badges you’ve printed could still be checked by whoever has its public half, but nobody could sign another with it.")
                    .fixedSize(horizontal: false, vertical: true)
                KeySheetButtons {
                    Button("Later", action: close).keyboardShortcut(.cancelAction)
                    Button("Back Up…") {
                        model.backUp()
                        close()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            } else {
                KeySheetHeading(title: "New Signing Key")
                Text(model.reason ?? "The name says whose badges the key is for. Whoever checks them sees it.").fixedSize(horizontal: false, vertical: true)
                TextField("Name:", text: $model.name, prompt: Text("Front Desk"))
                    .focused($isNaming)
                    .disabled(model.isBusy)
                if let problem = model.problem { PhotoProblemText(message: problem) }
                KeySheetButtons(isBusy: model.isBusy, busyWords: "Keeping the key…") {
                    Button("Cancel", action: close).keyboardShortcut(.cancelAction).disabled(model.isBusy)
                    Button("Make Key") { Task { await model.make() } }.keyboardShortcut(.defaultAction).disabled(!model.canMake)
                }
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { isNaming = true }
    }
}

// MARK: - Rename

@Observable
final class RenameKeyModel {
    let keys: SigningKeys
    let key: SigningKey
    var name: String
    private(set) var isBusy = false
    private(set) var problem: String?

    init(keys: SigningKeys, key: SigningKey) {
        self.keys = keys
        self.key = key
        name = key.name
    }

    var canRename: Bool { SigningKeys.tidy(name) != nil && !isBusy }

    /// Whether it's done.
    func rename() async -> Bool {
        guard canRename else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            try await keys.rename(key.id, to: name)
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }
}

struct RenameKeySheet: View {
    @Bindable var model: RenameKeyModel
    let close: () -> Void
    @FocusState private var isNaming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            KeySheetHeading(title: "Rename “\(model.key.name)”", key: model.key)
            TextField("Name:", text: $model.name).focused($isNaming).disabled(model.isBusy)
            Text("The name changes on this Mac only. The key’s number, and the badges signed with it, stay the same.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem = model.problem { PhotoProblemText(message: problem) }
            KeySheetButtons(isBusy: model.isBusy, busyWords: "Keeping the name…") {
                Button("Cancel", action: close).keyboardShortcut(.cancelAction).disabled(model.isBusy)
                Button("Rename") { Task { if await model.rename() { close() } } }.keyboardShortcut(.defaultAction).disabled(!model.canRename)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { isNaming = true }
    }
}

// MARK: - Back Up

@Observable
final class BackUpKeyModel {
    let keys: SigningKeys
    let key: SigningKey
    var password = ""
    var again = ""
    private(set) var isBusy = false
    private(set) var problem: String?
    /// The locked key, once it's made.
    private(set) var backup: Data?

    init(keys: SigningKeys, key: SigningKey) {
        self.keys = keys
        self.key = key
    }

    var strength: PasswordStrength { PasswordStrength(password) }
    /// Whether the two differ, once the second is as long as the first.
    var differs: Bool { !again.isEmpty && again != password && (again.count >= password.count || !password.hasPrefix(again)) }
    var canBackUp: Bool { strength.isEnough && again == password && !isBusy }

    /// Whether there's something to save.
    func lock() async -> Bool {
        guard canBackUp else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            backup = try await keys.backup(key.id, password: password)
            password = ""
            again = ""
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }
}

struct BackUpKeySheet: View {
    @Bindable var model: BackUpKeyModel
    let close: () -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            KeySheetHeading(title: "Back Up “\(model.key.name)”", key: model.key)
            Text("The backup holds the whole key, locked with a password. Whoever has both can sign badges as you.").fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Password:").gridColumnAlignment(.trailing)
                    SecureField("Password", text: $model.password).focused($isTyping)
                }
                GridRow {
                    Text("Once more:")
                    SecureField("Password once more", text: $model.again)
                }
            }
            .labelsHidden()
            .disabled(model.isBusy)
            // Room for the longest, so the sheet doesn't jump as it's typed.
            Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
            Label("Nobody can recover this password, DogTags included. Without it the backup is no use, so write it down and keep it safe.", systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
            if let problem = model.problem { PhotoProblemText(message: problem) }
            KeySheetButtons(isBusy: model.isBusy, busyWords: "Locking the key…") {
                Button("Cancel", action: close).keyboardShortcut(.cancelAction).disabled(model.isBusy)
                Button("Back Up…") { Task { if await model.lock() { close() } } }.keyboardShortcut(.defaultAction).disabled(!model.canBackUp)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { isTyping = true }
    }

    private var note: String {
        if model.password.isEmpty { return "At least \(KeyFile.shortestPassword) characters. Several words that have nothing to do with each other are easy to remember and hard to guess." }
        return model.differs ? "The two passwords aren’t the same." : model.strength.words
    }
}

// MARK: - Add Key

@Observable
final class AddKeyModel {
    let keys: SigningKeys
    let file: KeyFile
    /// The key as it will be called here.
    let key: SigningKey
    /// The numbers of other keys on this Mac that go by the same name, whether or not they could be read.
    let namesakes: [SigningKeyID]
    var password = ""
    private(set) var isBusy = false
    private(set) var problem: String?
    private(set) var added: SigningKey?

    init(keys: SigningKeys, file: KeyFile) {
        self.keys = keys
        self.file = file
        let key = SigningKeys.tidy(file.key)
        self.key = key
        namesakes = (keys.keys.map { ($0.id, $0.name) } + keys.troubles.map { ($0.id, $0.name) })
            .filter { $0.0 != key.id && $0.1.compare(key.name, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) == .orderedSame }.map(\.0)
    }

    /// What there is to say when another key has this one's name: anybody can give a key any name, and Verify Badge says who signed by it.
    var namesakeWarning: String? {
        guard let first = namesakes.first else { return nil }
        let others = namesakes.count == 1 ? "This isn’t the key called “\(key.name)” that’s on this Mac already. That one’s number is \(first)."
            : "This isn’t any of the \(namesakes.count.formatted()) keys called “\(key.name)” that are on this Mac already."
        return others + " Anybody can give a key that name. Before you add this one, compare the number above with whoever makes the badges, by phone or face to face, "
            + "even if somebody else sent you the file. If any of it differs, don’t add the key."
    }

    var isBackup: Bool { if case .backup = file { true } else { false } }
    var canAdd: Bool { !isBusy && (!isBackup || !password.isEmpty) }

    /// Whether it was added.
    func add() async -> Bool {
        guard canAdd else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            switch file {
            case let .publicKey(key): added = try await keys.add(key)
            case let .backup(locked): added = try await keys.restore(locked, password: password)
            }
            return true
        } catch {
            problem = error.localizedDescription
            password = ""
            return false
        }
    }
}

struct AddKeySheet: View {
    @Bindable var model: AddKeyModel
    let close: () -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            KeySheetHeading(title: "Add “\(model.key.name)”?")
            VStack(alignment: .leading, spacing: 4) {
                Text("The key’s number").font(.callout).foregroundStyle(.secondary)
                KeyNumber(id: model.key.id).font(.system(.title2, design: .monospaced))
            }
            if let warning = model.namesakeWarning {
                Label(warning, systemImage: "exclamationmark.triangle").fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            }
            if model.isBackup {
                Text("This is a backup of a whole key. With it, this Mac can sign badges as whoever made it.").fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline) {
                    Text("Password:")
                    SecureField("Password", text: $model.password).labelsHidden().focused($isTyping).disabled(model.isBusy)
                }
            } else {
                if model.namesakes.isEmpty {
                    Text("The file says nothing about who made it. Before you add it, compare this number with whoever sent it, by phone or face to face. If any of it differs, don’t add the key.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Codes signed with this key will then show as genuine. It can’t sign any.").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let problem = model.problem { PhotoProblemText(message: problem) }
            KeySheetButtons(isBusy: model.isBusy, busyWords: model.isBackup ? "Unlocking the key…" : "Keeping the key…") {
                Button("Cancel", action: close).keyboardShortcut(.cancelAction).disabled(model.isBusy)
                if model.isBackup, model.namesakes.isEmpty {
                    addButton.keyboardShortcut(.defaultAction)
                } else {
                    // Return doesn't add it: the number is there to be compared. Nor a backup that has another key's name.
                    addButton
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { isTyping = model.isBackup }
    }

    private var addButton: some View {
        Button("Add Key") {
            Task {
                if await model.add() { close() } else { isTyping = model.isBackup }
            }
        }
        .disabled(!model.canAdd)
    }
}

// MARK: - Which Key

/// Asks which key to sign with.
struct ChooseKeySheet: View {
    let signers: [SigningKey]
    /// What the button that goes on is called.
    let button: String
    let choose: (SigningKey) -> Void
    let close: () -> Void
    @State private var chosen: SigningKeyID?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            KeySheetHeading(title: "Sign With Which Key?")
            if signers.count > 6 {
                Picker("Key", selection: $chosen) {
                    ForEach(signers) { Text("\($0.name) (\($0.id.description))").tag(Optional($0.id)) }
                }
                .labelsHidden()
            } else {
                Picker("Key", selection: $chosen) {
                    ForEach(signers) { key in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(key.name).lineLimit(1).truncationMode(.middle)
                            Text(key.id.description).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        .tag(Optional(key.id))
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            KeySheetButtons {
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button(button) {
                    close()
                    if let key = signers.first(where: { $0.id == chosen }) { choose(key) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen == nil)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { chosen = chosen ?? signers.first?.id }
    }
}

// MARK: - Parts

private struct KeySheetHeading: View {
    let title: String
    var key: SigningKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline).lineLimit(2).truncationMode(.middle).accessibilityAddTraits(.isHeader)
            if let key { KeyNumber(id: key.id).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary) }
        }
    }
}

/// A key's number in groups of four, to compare. VoiceOver says it one character at a time.
struct KeyNumber: View {
    let id: SigningKeyID

    var body: some View {
        Text(id.description).textSelection(.enabled).speechSpellsOutCharacters().accessibilityLabel("Key number \(id.description)")
    }
}

/// A sheet's buttons, and what it's busy with.
private struct KeySheetButtons<Buttons: View>: View {
    var isBusy = false
    var busyWords = ""
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack {
            if isBusy {
                ProgressView().controlSize(.small)
                Text(busyWords).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            buttons
        }
        .padding(.top, 4)
    }
}
