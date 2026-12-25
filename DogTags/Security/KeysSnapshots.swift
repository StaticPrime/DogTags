#if DEBUG
import AppKit
import DogTagsKit

/// Pictures of signing keys' window and sheets, and of signed codes in the inspector. See `KeysCheck`.
enum KeysSnapshots {
    private typealias Support = SecurityCheckSupport

    private enum Screen: String, CaseIterable {
        case loading, refused, empty, list, target, new, made, rename, backup, addPublic, addBackup, addNamesake, addNamesakeBackup, delete, small
        case inspector, inspectorMissing, choose, export, exportAlone
    }

    static func take(_ names: String) async {
        let only = names.components(separatedBy: ",")
        for (name, isDark) in [("light", false), ("dark", true)] {
            NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            for screen in Screen.allCases where names == "all" || only.contains(screen.rawValue) { await picture(screen, "\(screen.rawValue)-\(name)") }
        }
    }

    private static func snapshot(_ window: NSWindow?, _ name: String) async {
        try? await Task.sleep(for: .milliseconds(600))
        Support.snapshot(window, name, for: "DTKeysSnapshots")
    }

    /// Keys made up for the picture, with days of their own.
    private static func kept(_ names: [(String, Bool)]) -> [KeptKey] {
        names.enumerated().map { index, item in
            let bench = Support.bench(item.0)
            var key = bench.key
            key.created = Date(timeIntervalSince1970: 1_772_000_000 + Double(index) * 5_000_000)
            return KeptKey(key, privateKey: item.1 ? bench.keyring.privateKey(key.id) : nil)
        }
    }

    private static func picture(_ screen: Screen, _ name: String) async {
        if [.inspector, .inspectorMissing, .choose, .export, .exportAlone].contains(screen) { return await badge(screen, name) }
        let store = MemoryKeyStore(isTemporary: screen == .list)
        let all = kept([("Front Desk", true), ("Summer Conference 2026 Volunteers and Speakers", true), ("Next Door", false)])
        if ![.empty, .refused, .loading].contains(screen) { all.forEach { try? store.keep($0) } }
        if screen == .refused { store.refuse(.denied) }
        if screen == .list { store.setTroubles([KeyTrouble(id: SigningKeyID(rawValue: "0123456789abcdef"), name: "Old Key", error: .damaged)]) }
        let keys = SigningKeys(store: screen == .loading ? SlowStore() : store, keyring: SigningKeyring())
        let controller = SigningKeysWindowController(keys: keys, panels: KeyPanels(open: { _ in [] }, save: { _, _, _, _ in nil })), window = controller.window!
        window.setFrameOrigin(NSPoint(x: 120, y: 160))
        if screen == .small { window.setContentSize(SigningKeysWindowController.smallestSize) }
        controller.showWindow(nil)
        if screen != .loading { await FieldsCheck.wait { !keys.isWaiting } }
        controller.model.selection = keys.keys.first?.id
        let sheets = controller.sheets
        func sheet(_ work: @escaping () async -> Void) async {
            Task { await work() }
            await FieldsCheck.wait { window.attachedSheet != nil }
            try? await Task.sleep(for: .milliseconds(300))
        }
        func type(_ text: String, _ index: Int = 0) {
            let fields = Support.views(NSTextField.self, in: window.attachedSheet?.contentView).filter(\.isEditable)
            guard fields.indices.contains(index) else { return }
            window.attachedSheet?.makeFirstResponder(fields[index])
            (fields[index].currentEditor() as? NSTextView)?.insertText(text, replacementRange: NSRange(location: 0, length: fields[index].stringValue.utf16.count))
        }
        switch screen {
        case .target: controller.model.isTarget = true
        case .new:
            await sheet { await sheets.make(on: window) }
        case .made:
            await sheet { await sheets.make(on: window) }
            type("Main Gate")
            try? await Task.sleep(for: .milliseconds(150))
            ControlDriver.control("Make Key", in: window.attachedSheet?.contentView)?.press()
            await FieldsCheck.wait { keys.keys.count == 4 }
        case .rename: await sheet { if let key = keys.keys.first { await sheets.rename(key, on: window) } }
        case .backup:
            await sheet { if let key = keys.keys.first { await sheets.backUp(key.id, on: window) } }
            type("Front Desk 2026")
        case .addPublic, .addBackup, .addNamesake, .addNamesakeBackup:
            let bench = Support.bench([.addPublic, .addBackup].contains(screen) ? "Riverside Community Center" : "Front Desk"), folder = Support.folder("DTKeysSnapshots"), file = folder.appendingPathComponent("Key.dogtagskey")
            try? ([.addPublic, .addNamesake].contains(screen) ? KeyFile.data(for: bench.key) : KeyFile.backup(of: bench.key.id, in: bench.keyring, password: "paper lamp river stone")).write(to: file)
            await sheet { await sheets.add([file], on: window) }
            if screen == .addBackup {
                type("paper lamp")
                try? await Task.sleep(for: .milliseconds(150))
                ControlDriver.control("Add Key", in: window.attachedSheet?.contentView)?.press()
                try? await Task.sleep(for: .milliseconds(1800))
            }
        case .delete: await sheet { if let key = keys.keys.first { await sheets.delete(key.id, on: window) } }
        default: break
        }
        await snapshot(window, name)
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.close()
    }

    private static func badge(_ screen: Screen, _ name: String) async {
        let keys = SigningKeys.shared
        keys.forget()
        guard let one = try? await keys.makeKey(named: "Front Desk"), let two = try? await keys.makeKey(named: "Side Door") else { return }
        let missing = SigningKeyID(rawValue: "0123456789abcdef")
        let signing = CodeSigning(key: screen == .inspectorMissing ? missing : one.id, keyName: screen == .inspectorMissing ? "Summer Conference" : one.name, expires: UUID())
        var design = KeysCheck.badge(signed: signing)
        if screen == .exportAlone { design.data.records = [] }
        let bench = FieldsCheck.Bench(design), window = bench.window.window
        window?.setFrame(NSRect(x: 80, y: 80, width: 1180, height: 860), display: true)
        if let id = bench.layers.last?.id { bench.controller.select([id]) }
        let run = BadgeRun(design: design, assets: AssetStore())
        switch screen {
        case .choose:
            bench.window.chooseSigningKey(button: "Insert") { _ in }
            await FieldsCheck.wait { window?.attachedSheet != nil }
        case .export, .exportAlone:
            Task { _ = await bench.window.askAboutSignedCodes(in: run, of: design.data.records, on: [.front]) }
            await FieldsCheck.wait { window?.attachedSheet != nil }
        default:
            // Down to the signature, and what's said about it.
            try? await Task.sleep(for: .milliseconds(500))
            let scrolls = Support.views(NSScrollView.self, in: bench.window.inspectorItem.viewController.view)
            if let scroll = scrolls.max(by: { $0.frame.height < $1.frame.height }), let content = scroll.documentView {
                let end = max(content.frame.height - scroll.contentView.bounds.height + scroll.contentInsets.bottom, 0)
                scroll.contentView.scroll(to: NSPoint(x: 0, y: content.isFlipped ? end * 0.62 : end * 0.38))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        await snapshot(window, name)
        if let sheet = window?.attachedSheet { window?.endSheet(sheet) }
        bench.end()
        for key in [one, two] { try? await keys.delete(key.id) }
    }

    /// Never gets there.
    private nonisolated final class SlowStore: KeyStore {
        let isTemporary = false
        func keys() throws -> (keys: [KeptKey], troubles: [KeyTrouble]) {
            Thread.sleep(forTimeInterval: 3)
            return ([], [])
        }
        func read(_ id: SigningKeyID) throws -> KeptKey? { nil }
        func keep(_ key: KeptKey) throws {}
        func remove(_ id: SigningKeyID) throws {}
    }
}
#endif
