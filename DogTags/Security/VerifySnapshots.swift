#if DEBUG
import AppKit
import DogTagsKit

/// Pictures of Verify Badge in every state. See `VerifyCheck`.
enum VerifySnapshots {
    private typealias Support = SecurityCheckSupport

    private enum Screen: String, CaseIterable {
        case ready, genuine, expired, forged, unknown, unreadable, notSigned, several, past, long, refusedKeys, noKeys, unread
        case off, asking, denied, restricted, noCamera, paused, starting, picture, noCode, garbled, target, small
    }

    static func take(_ names: String) async {
        let only = names.components(separatedBy: ",")
        for (name, isDark) in [("light", false), ("dark", true)] {
            NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            for screen in Screen.allCases where names == "all" || only.contains(screen.rawValue) { await picture(screen, "\(screen.rawValue)-\(name)") }
        }
    }

    private static func picture(_ screen: Screen, _ name: String) async {
        let codes = VerifyCheck.Codes(), store = MemoryKeyStore()
        if screen != .noKeys { try? store.keep(KeptKey(codes.key, privateKey: nil)) }
        if screen == .refusedKeys || screen == .unread { store.refuse(.denied) }
        let keys = SigningKeys(store: store, keyring: SigningKeyring())
        let camera = StillCamera(access: [.off: .notAsked, .asking: .notAsked, .denied: .denied, .restricted: .restricted][screen] ?? .allowed,
                                 cameraNames: screen == .noCamera ? [] : ["Built-in Camera", "iPhone"])
        camera.isSlow = screen == .starting
        let model = VerifyModel(keys: keys, defaults: nil) { camera }
        let controller = VerifyWindowController(model: model, panels: KeyPanels(open: { _ in [] }, save: { _, _, _, _ in nil }), choosePicture: { _ in nil }), window = controller.window!
        model.announce = { _ in }
        window.setFrameOrigin(NSPoint(x: 100, y: 120))
        if screen == .small { window.setContentSize(VerifyWindowController.smallestSize) }
        controller.showWindow(nil)
        await keys.load()
        // Whatever is in front on this Mac.
        model.setInFront(false)
        model.setInFront(true)
        if screen == .paused { model.setInFront(false) }
        func see(_ texts: [String]) async {
            guard let scene = Support.scene(texts.compactMap { Support.card($0) }) else { return }
            for _ in 0..<3 { await camera.see(scene) }
            await FieldsCheck.wait(3) { model.shown?.codes.count == texts.count }
        }
        switch screen {
        case .genuine, .small: await see([codes.genuine])
        case .expired: await see([codes.expired])
        case .forged: await see([codes.forged])
        case .unknown: await see([codes.unknown])
        case .unreadable: await see([codes.unreadable])
        case .notSigned: await see([codes.plain])
        case .several: await see([codes.genuine, codes.forged, codes.plain])
        case .unread: await see([codes.genuine])
        case .past:
            await see([codes.genuine])
            await camera.see(SyntheticPerson.picture())
            let clock = model.clock
            model.clock = { clock() + 5 }
            model.tick()
        case .long:
            let text = try? codes.keyring.sign(SignedCode(key: codes.key.id, value: String(repeating: "Ana Silva, Conference Volunteer, Hall B, Table 14; ", count: 9), expiry: "2099-06-30"))
            await model.check(typed: text ?? "")
        case .asking: Task { await model.turnCameraOn() }
        case .picture, .noCode:
            guard let scene = Support.scene([codes.expired].compactMap { Support.card($0) }) else { break }
            let image = screen == .picture ? scene : SyntheticPerson.picture()
            await model.check(picture: NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) ?? Data())
        case .garbled: await model.check(typed: codes.genuine.replacingOccurrences(of: ":", with: "M").replacingOccurrences(of: "1", with: "&"))
        case .target: model.isTarget = true
        default: break
        }
        try? await Task.sleep(for: .milliseconds(500))
        Support.snapshot(window, name, for: "DTVerifySnapshots")
        window.close()
    }
}
#endif
