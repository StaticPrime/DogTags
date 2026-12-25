#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// `-DTVerifyCheck YES` checks File ▸ Verify Badge: what each code is said to be, a camera that's only drawings (holding codes drawn as DogTags
/// prints them, which Vision reads), a scanner's typing, pictures, and that the camera is only on while the window is in front. It prints a
/// line for anything wrong, then `DTVerifyCheck: n of m checks, passed`, and exits 1 if any failed. `-DTVerifyOnly model,window` runs only some.
///
/// `-DTVerifySnapshots all` pictures every state instead, light and dark, each PNG as base64 after `DTVerifySnapshotsData name.png: `.
///
/// It never turns on a camera, opens a panel, reads a file of the person's or touches their clipboard.
enum VerifyCheck {
    private typealias Support = SecurityCheckSupport
    private static let counter = Support.Counter("DTVerifyCheck")

    static func runIfRequested() {
        let defaults = UserDefaults.standard, checks = defaults.bool(forKey: "DTVerifyCheck"), pictures = defaults.string(forKey: "DTVerifySnapshots")
        guard checks || pictures != nil else { return }
        guard KeyStores.isDebugLaunch else { return print("DTVerifyCheck: only with a flag") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                if checks {
                    await counter.run([("answers", checkAnswers), ("reading", checkReading), ("model", checkModel), ("camera", checkCamera), ("pictures", checkPictures),
                                       ("scanner", checkScanner), ("window", checkWindow), ("closing", checkClosing), ("untouched", checkUntouched)], only: defaults.string(forKey: "DTVerifyOnly"))
                }
                if let pictures { await VerifySnapshots.take(pictures) }
                fflush(stdout)
                exit(counter.failed == 0 ? 0 : 1)
            }
        }
    }

    private static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") { counter.check(name, condition, detail()) }
    private static func wait(_ seconds: Double = 10, until condition: () -> Bool) async -> Bool { await FieldsCheck.wait(seconds, until: condition) }

    // MARK: Things to check

    /// A key and one code of each sort.
    final class Codes {
        let keyring = SigningKeyring()
        let key: SigningKey
        let genuine: String, other: String, expired: String, forged: String, unknown: String, unreadable: String
        let plain = "https://example.com/badges/1042"
        /// The key the unknown code was signed with, as its owner would send it.
        let strangers = Support.bench("Next Door")

        init() {
            key = keyring.makeKey(named: "Front Desk")
            func sign(_ value: String, _ expiry: String? = nil, _ bench: (keyring: SigningKeyring, key: SigningKey)) -> String {
                (try? bench.keyring.sign(SignedCode(key: bench.key.id, value: value, expiry: expiry))) ?? ""
            }
            genuine = sign("A-1042", "2099-06-30", (keyring, key))
            other = sign("A-1043", nil, (keyring, key))
            expired = sign("A-0977", "2026-06-30", (keyring, key))
            unknown = sign("V-7", nil, strangers)
            // Another badge's signature on a value of its own.
            forged = Self.forged(from: genuine)
            unreadable = String(genuine.dropLast(40))
        }

        /// A signed code with a character of its text changed, that still reads as one.
        static func forged(from text: String) -> String {
            var characters = Array(text)
            for index in stride(from: characters.count - 30, to: 40, by: -1) {
                let before = characters[index]
                characters[index] = before == "1" ? "2" : "1"
                let changed = String(characters)
                if case .unreadable = SigningKeyring().check(changed) { characters[index] = before } else if changed != text { return changed }
            }
            return text
        }

        /// The app's keys, with this one among them, in memory.
        func keys() -> SigningKeys {
            let store = MemoryKeyStore()
            try? store.keep(KeptKey(key, privateKey: nil))
            return SigningKeys(store: store, keyring: SigningKeyring())
        }
    }

    // MARK: Answers

    private static func checkAnswers() async {
        let codes = Codes(), keyring = codes.keyring
        func answer(_ text: String) -> CodeAnswer { CodeAnswer(keyring.check(text)) }
        let genuine = answer(codes.genuine)
        check("a genuine code", genuine.verdict == .genuine && genuine.value == "A-1042" && genuine.keyName == "Front Desk" && genuine.lastDay?.contains("2099") == true && genuine.keyID == codes.key.id, "\(genuine)")
        check("says to compare it, and nothing of the card", genuine.spoken.contains(CodeAnswer.compare) && !genuine.spoken.lowercased().contains("badge is genuine"), genuine.spoken)
        check("one that never expires", answer(codes.other).lastDay == "It doesn’t expire")
        let expired = answer(codes.expired)
        check("an expired one says since when", expired.verdict == .expired && expired.explanation.contains("2026") && expired.isAsSigned, expired.explanation)
        let forged = answer(codes.forged)
        check("a changed one", forged.verdict == .forged && !forged.isAsSigned && forged.valueTitle == "The code claims" && forged.lastDay == nil && !forged.spoken.contains(CodeAnswer.compare), "\(forged)")
        let unknown = answer(codes.unknown)
        check("one by an unknown key has its number", unknown.verdict == .unknownKey && unknown.keyID == codes.strangers.key.id && unknown.explanation.contains("no telling"), "\(unknown)")
        check("a key that couldn't be read isn't called unknown", CodeAnswer(keyring.check(codes.unknown)) { _ in .denied }.verdict == .keyUnread)
        check("one that's cut short", answer(codes.unreadable).verdict == .unreadable && answer("DT2:ABC").verdict == .unreadable)
        let plain = answer(codes.plain)
        check("one that isn't signed, and what it says", plain.verdict == .notSigned && plain.value == codes.plain && plain.explanation.contains("Anybody could have made it"))
        let all: [CodeAnswer.Verdict] = [.notSigned, .genuine, .expired, .unreadable, .unknownKey, .keyUnread, .forged]
        check("each has words and a shape of its own", Set(all.map(\.title)).count == all.count && Set(all.map(\.symbol)).count == all.count
              && all.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil })

        check("what can't be seen is marked", CodeAnswer.shown("A\u{202E}24\u{0000}\u{200B}") == "A\u{FFFD}24\u{FFFD}\u{FFFD}", CodeAnswer.shown("A\u{202E}24\u{0000}\u{200B}"))
        check("lines come out as one", CodeAnswer.shown(" Ana\r\n\tSilva \u{2028} x ") == "Ana Silva x", CodeAnswer.shown(" Ana\r\n\tSilva \u{2028} x "))
        check("letters of every script stay", CodeAnswer.shown("José می‌خواهم क्‍ष 北京") == "José می‌خواهم क्‍ष 北京")
        let start = Date(), long = CodeAnswer.shown(String(repeating: "x", count: 1_000_000)), piled = CodeAnswer.shown("a" + String(repeating: "\u{0301}", count: 50_000))
        check("however long it is", long.count == CodeAnswer.longestShown + 1 && piled == "\u{FFFD}" && Date().timeIntervalSince(start) < 1)
        check("a day that isn't one is left as it is", CodeAnswer.day("someday") == "someday")
    }

    // MARK: Reading

    private static func checkReading() async {
        let codes = Codes()
        for kind in [Symbology.qr, .aztec, .dataMatrix, .pdf417] {
            guard let card = Support.card(codes.genuine, kind), let scene = Support.scene([card]) else { return check("a card with \(kind)", false) }
            let found = await Task.detached { CodeReader.texts(in: .still(scene)) }.value
            check("a signed \(kind.title) held up reads as it was signed", found == [codes.genuine], "\(found)")
        }
        if let card = Support.card("E-00042", .code128), let scene = Support.scene([card]) {
            check("so does another badge's bars", await Task.detached { CodeReader.texts(in: .still(scene)) }.value == ["E-00042"])
        }
        let two = Support.scene([codes.genuine, codes.plain])
        check("two at once are both read", await Set(Task.detached { CodeReader.texts(in: .still(two)) }.value) == [codes.genuine, codes.plain])
        let none = SyntheticPerson.picture()
        check("a face is no code", await Task.detached { CodeReader.texts(in: .still(none)) + CodeReader.texts(inPicture: none) }.value.isEmpty)
        // A picture that's nothing but the code, to its edges.
        if let card = Support.card(codes.genuine) {
            let scale = Double(card.width) / 85.6
            let tight = card.cropping(to: CGRect(x: 48.5 * scale, y: 16.5 * scale, width: 33 * scale, height: 33 * scale))
            if let tight { check("a picture of only the code reads", await Task.detached { CodeReader.texts(inPicture: tight) }.value == [codes.genuine]) }
        }
    }

    // MARK: The model

    /// A model with a clock that goes when it's told to, and what it read out.
    private final class Bench {
        let codes = Codes()
        let model: VerifyModel
        var cameras: [StillCamera] = []
        var said: [String] = []
        var now = 100.0
        var camera: StillCamera? { cameras.last { $0.isRunning } }
        var access = CameraAccess.allowed
        var names = ["Still Camera"]
        let keys: SigningKeys
        /// Camera by camera, whether each that was started was stopped.
        var isAllOff: Bool { cameras.allSatisfy { !$0.isRunning } }

        init(keys: SigningKeys? = nil) {
            let keys = keys ?? codes.keys(), made = Box()
            self.keys = keys
            model = VerifyModel(keys: keys, defaults: nil) { made.make() }
            made.make = { [unowned self] in
                let camera = StillCamera(access: self.access, cameraNames: self.names)
                self.cameras.append(camera)
                return camera
            }
            model.announce = { [unowned self] in self.said.append($0) }
            model.clock = { [unowned self] in self.now }
        }

        private final class Box { var make: () -> any CameraSource = { StillCamera() } }

        func open() async {
            model.open()
            await keys.load()
            model.setInFront(true)
        }

        /// Frames with these texts in them, a tenth of a second apart.
        func see(_ texts: [String], frames: Int = 2) {
            for _ in 0..<frames {
                now += 0.1
                model.saw(texts, at: now)
            }
        }

        var verdicts: [CodeAnswer.Verdict] { model.shown?.codes.map(\.answer.verdict) ?? [] }
    }

    private static func checkModel() async {
        let bench = Bench(), model = bench.model, codes = bench.codes
        await bench.open()
        bench.see([codes.genuine], frames: 1)
        check("a genuine code is answered at once", bench.verdicts == [.genuine] && bench.said.count == 1, "\(bench.verdicts) \(bench.said)")
        let answer = model.shown
        bench.see([codes.genuine], frames: 50)
        check("held still, it doesn't flicker or repeat", model.shown == answer && bench.said.count == 1)
        for _ in 0..<20 {
            bench.see([], frames: 6)
            bench.see([codes.genuine], frames: 1)
        }
        check("nor when some frames miss it", model.shown == answer && bench.said.count == 1, "\(bench.said.count)")
        bench.see([codes.other])
        bench.see([codes.other], frames: 10)
        check("another takes its place", model.shown?.codes.map(\.text) == [codes.other] && bench.said.last?.contains("A-1043") == true, "\(String(describing: model.shown))")

        // A forgery has to be read twice the same: a slip in one frame isn't one.
        bench.see([], frames: 12)
        model.clear()
        var count = bench.said.count
        bench.see([codes.forged], frames: 1)
        check("a slip in one frame isn't called a forgery", model.shown == nil && bench.said.count == count)
        bench.see([codes.forged], frames: 1)
        check("one that's read twice is", bench.verdicts == [.forged] && bench.said.last?.hasPrefix("Not Genuine") == true)

        // Several at once.
        bench.see([codes.genuine, codes.forged, codes.plain, codes.expired, codes.unknown])
        check("with several in view the worst comes first, and none is hidden", bench.verdicts == [.forged, .unknownKey, .expired, .genuine, .notSigned], "\(bench.verdicts)")
        check("and is read out first", bench.said.last?.hasPrefix("5 codes. Not Genuine") == true, bench.said.last ?? "")
        count = bench.said.count
        bench.see([codes.genuine, codes.plain], frames: 20)
        check("a badge's plain code beside its signed one doesn't outrank it", bench.verdicts == [.genuine, .notSigned], "\(bench.verdicts)")
        check("and what's been read out isn't again", bench.said.count == count, bench.said.last ?? "")

        // Gone.
        bench.now += 1
        model.tick()
        check("an answer stays a moment after its badge", model.shown?.isPast == false)
        bench.now += 1.5
        model.tick()
        check("and then is the last one's", model.shown?.isPast == true && bench.verdicts.first == .genuine)
        count = bench.said.count
        bench.see([codes.genuine, codes.plain], frames: 1)
        bench.see([codes.genuine, codes.plain], frames: 5)
        check("held up again, it's read out again", model.shown?.isPast == false && bench.said.count >= count + 1)
        bench.now += VerifyModel.gone + 1
        model.tick()
        check("and with nobody there it goes", model.shown == nil)

        // Keys that come and go.
        bench.see([codes.unknown])
        check("a stranger's code is by an unknown key", bench.verdicts == [.unknownKey])
        _ = try? await bench.keys.add(codes.strangers.key)
        check("until their key is added", await wait(until: { bench.verdicts == [.genuine] }), "\(bench.verdicts)")
        try? await bench.keys.delete(codes.strangers.key.id)
        check("and again when it goes", await wait(until: { bench.verdicts == [.unknownKey] }))
        model.close()
        check("closed, it keeps nothing", model.shown == nil && bench.isAllOff)

        // Keys that can't be read.
        let store = MemoryKeyStore()
        try? store.keep(KeptKey(codes.key, privateKey: nil))
        store.refuse(.locked)
        let locked = Bench(keys: SigningKeys(store: store, keyring: SigningKeyring()))
        await locked.open()
        locked.see([codes.genuine])
        check("without its keys it doesn't judge", locked.verdicts == [.keyUnread] && locked.model.shown?.codes.first?.answer.explanation.contains("locked") == true, "\(locked.verdicts)")
        locked.see([codes.plain, codes.genuine])
        store.refuse(nil)
        await locked.model.tryKeysAgain()
        check("and does once they're read", locked.verdicts == [.genuine, .notSigned], "\(locked.verdicts)")
        locked.model.close()

        // Many codes, and hostile ones.
        let many = Bench()
        await many.open()
        let start = Date()
        for index in 0..<200 { many.see((0..<20).map { "junk \(index) \($0) " + String(repeating: "\u{202E}x", count: 2000) }, frames: 1) }
        check("a flood of codes is kept up with", Date().timeIntervalSince(start) < 5, "\(Date().timeIntervalSince(start)) s")
        many.model.close()
    }

    // MARK: The camera

    private static func checkCamera() async {
        // Real frames, through Vision.
        let bench = Bench(), model = bench.model, codes = bench.codes
        await bench.open()
        check("an allowed camera is on as the window opens", model.cameraState == .live && bench.camera != nil && bench.cameras.map(\.asked).allSatisfy { $0 == 0 })
        let genuine = Support.scene([codes.genuine]), forged = Support.scene([codes.forged]), both = Support.scene([codes.genuine, codes.forged]), face = SyntheticPerson.picture()
        await bench.camera?.see(genuine)
        check("a badge held up to it is read", await wait(until: { bench.verdicts == [.genuine] }), "\(bench.verdicts)")
        for _ in 0..<2 {
            bench.now += 0.3
            await bench.camera?.see(both)
        }
        check("with a forgery beside it, that comes first", await wait(until: { bench.verdicts == [.forged, .genuine] }), "\(bench.verdicts)")
        for _ in 0..<2 {
            bench.now += 0.5
            await bench.camera?.see(forged)
        }
        check("and alone when the other goes", await wait(until: { bench.verdicts == [.forged] }), "\(bench.verdicts)")
        bench.now += 3
        await bench.camera?.see(face)
        model.tick()
        check("a face is nobody's answer", model.shown?.isPast == true)

        // Only in front.
        let first = bench.camera
        model.setInFront(false)
        check("behind another window it's off", model.cameraState == .paused && first?.isRunning == false && first?.stops == 1 && bench.isAllOff && model.camera == nil)
        let before = model.shown
        await first?.see(genuine)
        try? await Task.sleep(for: .milliseconds(100))
        check("and sees nothing", model.shown == before)
        model.setInFront(true)
        check("in front again it's on", model.cameraState == .live && bench.camera != nil && bench.camera !== first)
        model.turnCameraOff()
        check("it can be turned off", model.cameraState == .off && bench.isAllOff)
        model.setInFront(false)
        model.setInFront(true)
        check("and stays off", model.cameraState == .off && bench.isAllOff)
        await model.turnCameraOn()
        check("until it's turned on", model.cameraState == .live && bench.camera != nil)
        bench.camera?.unplug()
        check("one that's unplugged is missed", model.cameraState == .noCamera)
        model.close()
        check("closing turns it off", bench.isAllOff && model.camera == nil && bench.cameras.filter { $0.starts > 0 }.allSatisfy { $0.stops == 1 })

        // Permission.
        for (access, state) in [(CameraAccess.notAsked, VerifyModel.CameraState.off), (.denied, .denied), (.restricted, .restricted)] {
            let other = Bench()
            other.access = access
            await other.open()
            check("\(access) is shown as \(state)", other.model.cameraState == state && other.isAllOff && other.cameras.allSatisfy { $0.asked == 0 })
            await other.model.check(typed: codes.plain)
            check("and a scanner works without it", other.verdicts == [.notSigned])
            other.model.close()
        }
        for isAllowed in [true, false] {
            let other = Bench()
            other.access = .notAsked
            await other.open()
            let asking = Task { await other.model.turnCameraOn() }
            check("pressing the button asks", await wait(until: { other.cameras.last?.asked == 1 }) && other.model.cameraState == .asking)
            // macOS's question takes the front.
            other.model.setInFront(false)
            other.access = isAllowed ? .allowed : .denied
            other.cameras.last?.answer(isAllowed)
            await asking.value
            other.model.setInFront(true)
            check("answered \(isAllowed ? "yes, it's on" : "no, it says so")", other.model.cameraState == (isAllowed ? .live : .denied), "\(other.model.cameraState)")
            other.model.close()
            check("and off when it's closed", other.isAllOff)
        }
        let none = Bench()
        none.names = []
        await none.open()
        check("a Mac with no camera", none.model.cameraState == .noCamera)
        none.model.close()
        let closing = Bench()
        closing.access = .notAsked
        await closing.open()
        let asking = Task { await closing.model.turnCameraOn() }
        await FieldsCheck.wait { closing.cameras.last?.asked == 1 }
        closing.model.close()
        closing.access = .allowed
        closing.cameras.last?.answer(true)
        await asking.value
        check("allowed after the window has gone, it stays off", closing.isAllOff && closing.model.cameraState == .off)
    }

    // MARK: Pictures

    private static func png(_ image: CGImage) -> Data { NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) ?? Data() }

    private static func checkPictures() async {
        let bench = Bench(), model = bench.model, codes = bench.codes, folder = Support.folder("DTVerifyCheck Pictures")
        await bench.open()
        let file = folder.appendingPathComponent("Badge.png")
        try? png(Support.scene([codes.expired])).write(to: file)
        await model.check(file: file)
        check("a picture's code is checked", bench.verdicts == [.expired] && model.picture != nil, "\(bench.verdicts) \(model.pictureProblem ?? "")")
        check("with the camera off meanwhile", bench.isAllOff && model.cameraState == .off)
        bench.now += 1000
        model.tick()
        check("its answer stays as long as it does", bench.verdicts == [.expired] && model.shown?.isPast == false)
        model.clear()
        check("put away, the camera's on again", model.picture == nil && model.shown == nil && model.cameraState == .live)
        await model.check(picture: png(SyntheticPerson.picture()))
        check("a picture with no code says so", model.shown == nil && model.pictureProblem?.contains("No code was found") == true && bench.said.last?.contains("No code") == true)
        await model.check(picture: Data("not a picture".utf8))
        check("so does a file that's no picture", model.pictureProblem != nil && model.shown == nil && !model.isReadingPicture, model.pictureProblem ?? "")
        await model.check(file: folder.appendingPathComponent("Gone.png"))
        check("and one that's gone", model.pictureProblem != nil)
        await model.check(file: folder)
        check("and a folder", model.pictureProblem != nil)
        // The camera goes on looking until the picture is there. What it sees meanwhile has nothing to do with the picture.
        for (kind, picture) in [("with no code", png(SyntheticPerson.picture())), ("that can't be read", Data("not a picture".utf8))] {
            model.clear()
            let reading = Task { await model.check(picture: picture) }
            await Task.yield()
            check("a picture \(kind) is being read", model.isReadingPicture && model.cameraState == .live)
            bench.see([codes.genuine], frames: 3)
            await reading.value
            check("a badge seen while a picture \(kind) was read isn't its answer", model.shown == nil && model.pictureProblem != nil, "\(bench.verdicts) \(model.pictureProblem ?? "")")
        }
        bench.see([codes.genuine], frames: 5)
        check("nor does one that's still held up take the place of what's wrong with the picture", model.shown == nil && model.pictureProblem != nil, "\(bench.verdicts)")
        bench.see([], frames: 12)
        bench.see([codes.genuine])
        check("until it's held up again", bench.verdicts == [.genuine], "\(bench.verdicts)")
        bench.now += VerifyModel.gone + 1
        model.tick()
        check("what was wrong with a picture is over once a badge is held up", model.shown == nil && model.pictureProblem == nil, model.pictureProblem ?? "")
        // Nor is a code that's scanned meanwhile.
        let blank = Task { await model.check(picture: png(SyntheticPerson.picture())) }
        await Task.yield()
        await model.check(typed: codes.genuine)
        await blank.value
        check("a code scanned while a picture is read takes over from it", bench.verdicts == [.genuine] && model.picture == nil && model.pictureProblem == nil, "\(bench.verdicts) \(model.pictureProblem ?? "")")
        await model.check(typed: codes.genuine)
        check("a scanner's code takes over from a picture", bench.verdicts == [.genuine] && model.picture == nil && model.pictureProblem == nil)
        // Two in a row: the later one counts.
        let slow = png(Support.scene([codes.genuine, codes.forged])), quick = png(Support.scene([codes.plain]))
        async let first: Void = model.check(picture: slow)
        async let second: Void = model.check(picture: quick)
        _ = await (first, second)
        check("of two pictures the last one stays", bench.verdicts == [.notSigned] || bench.verdicts == [.forged, .genuine], "\(bench.verdicts)")
        // Closed in the middle.
        let reading = Task { await model.check(picture: slow) }
        await Task.yield()
        model.close()
        await reading.value
        check("closed in the middle of one, nothing comes back", model.shown == nil && model.picture == nil && bench.isAllOff)
    }

    // MARK: Scanners

    private static func window(_ bench: Bench, choose: @escaping (NSWindow) async -> URL? = { _ in nil }, panels: KeyPanels = KeyPanels(open: { _ in [] }, save: { _, _, _, _ in nil })) -> VerifyWindowController {
        let controller = VerifyWindowController(model: bench.model, panels: panels, choosePicture: choose)
        controller.scanField.text.pasteboard = Support.pasteboard([])
        bench.model.announce = { [unowned bench] in bench.said.append($0) }
        controller.showWindow(nil)
        controller.window?.center()
        return controller
    }

    /// Types as a scanner does: every key, quickly, and then the last one.
    private static func scan(_ text: String, ending: (String, UInt16) = ("\r", 36), in window: NSWindow) {
        Support.type(text, in: window)
        FieldsCheck.press(ending.0, ending.1, in: window)
    }

    private static func checkScanner() async {
        let bench = Bench(), codes = bench.codes, controller = window(bench), window = controller.window!, field = controller.scanField.text
        defer { window.close() }
        await bench.keys.load()
        check("the field has the keyboard as the window opens", await wait(until: { window.firstResponder === field }), "\(String(describing: window.firstResponder))")
        scan(codes.genuine, in: window)
        check("a scanned code is checked at Return", await wait(until: { bench.verdicts == [.genuine] }) && field.string.isEmpty, "\(bench.verdicts) “\(field.string)”")
        // Codes have spaces in them, two together at times, and other things macOS likes to put right.
        var spaced = ""
        for number in 0..<20_000 where spaced.isEmpty {
            let text = (try? codes.keyring.sign(SignedCode(key: codes.key.id, value: "S-\(number)"))) ?? ""
            if text.contains("  "), text.contains("--") || number > 3000 { spaced = text }
        }
        scan(spaced, in: window)
        check("one with two spaces in a row stays as it was", await wait(until: { bench.model.shown?.codes.first?.text == spaced }) && bench.verdicts == [.genuine], bench.model.shown?.codes.first?.text ?? "nothing")
        scan(codes.genuine, ending: ("\t", 48), in: window)
        check("a scanner that ends with Tab works too", await wait(until: { bench.model.shown?.codes.first?.text == codes.genuine }) && window.firstResponder === field)
        scan(codes.expired.lowercased(), in: window)
        check("and one with Caps Lock on", await wait(until: { bench.verdicts == [.expired] }), "\(bench.verdicts)")
        let said = bench.said.count
        scan(codes.expired, in: window)
        check("scanned again, it's read out again", await wait(until: { bench.said.count == said + 1 }))
        // Typed for a French keyboard on an American one, a colon and digits come out as other things.
        scan(codes.genuine.replacingOccurrences(of: ":", with: "M").replacingOccurrences(of: "1", with: "&"), in: window)
        check("a scanner set for another keyboard is told of", await wait(until: { bench.model.shown?.hint == VerifyModel.garbledHint }) && bench.verdicts == [.notSigned])
        scan("E-00042", in: window)
        check("an ordinary code isn't", await wait(until: { bench.model.shown?.codes.first?.text == "E-00042" }) && bench.model.shown?.hint == nil)
        // A genuine badge isn't turned away without a word because of what was typed before it.
        for (kind, text, verdict) in [("a key pressed by mistake", "x" + codes.genuine, CodeAnswer.Verdict.notSigned), ("the badge before it", codes.other + codes.genuine, .unreadable),
                                      ("a key, with Caps Lock on", "x" + codes.genuine.lowercased(), .notSigned)] {
            scan(text, in: window)
            check("a code after \(kind) is told of", await wait(until: { bench.model.shown?.codes.first?.text == text }) && bench.model.shown?.hint == VerifyModel.joinedHint && bench.verdicts == [verdict],
                  "\(bench.verdicts) \(bench.model.shown?.hint ?? "no hint")")
        }
        // These two letters come to "0DT1:G" in base 45.
        let chance = (try? codes.keyring.sign(SignedCode(key: codes.key.id, value: "箆M-1042"))) ?? ""
        scan(chance, in: window)
        check("a genuine code that happens to have the start of one in it is only genuine", await wait(until: { bench.model.shown?.codes.first?.text == chance })
              && VerifyModel.isJoined(chance) && bench.model.shown?.hint == nil && bench.verdicts == [.genuine], "\(chance) \(bench.verdicts)")
        scan("E-00042", in: window)
        _ = await wait(until: { bench.model.shown?.codes.first?.text == "E-00042" })
        FieldsCheck.press("\r", 36, in: window)
        try? await Task.sleep(for: .milliseconds(100))
        check("Return by itself changes nothing", bench.model.shown?.codes.first?.text == "E-00042")

        // Wherever the keyboard was.
        window.makeFirstResponder(nil)
        scan(codes.genuine, in: window)
        check("typing anywhere in the window goes to the field", await wait(until: { bench.verdicts == [.genuine] }) && window.firstResponder === field)
        field.string = ""
        Support.type(String(repeating: "x", count: ScanTextView.longest + 40), in: window)
        check("nobody can type forever", field.string.utf16.count == ScanTextView.longest, "\(field.string.utf16.count)")
        field.string = ""

        // Pasting.
        field.pasteboard = Support.pasteboard([codes.forged + "\n" as NSString])
        field.paste(nil)
        check("a pasted code waits for Return", field.string == codes.forged)
        field.check()
        check("and is checked", await wait(until: { bench.verdicts == [.forged] }))
        field.pasteboard = Support.pasteboard([NSImage(cgImage: Support.scene([codes.expired]), size: .zero)])
        check("a picture can be pasted", field.validateUserInterfaceItem(NSMenuItem(title: "", action: #selector(NSText.paste(_:)), keyEquivalent: "")))
        field.paste(nil)
        check("and is checked too", await wait(until: { bench.verdicts == [.expired] && bench.model.picture != nil }), "\(bench.verdicts) \(bench.model.pictureProblem ?? "")")

        // The camera was looking at one badge when another was scanned.
        bench.model.clear()
        bench.model.setInFront(true)
        guard bench.model.cameraState == .live else { return check("the camera's on for the last of it", NSApp.isActive == false, "\(bench.model.cameraState)") }
        bench.see([codes.genuine])
        await bench.model.check(typed: codes.expired)
        bench.see([codes.genuine], frames: 5)
        check("a scanned code isn't pushed aside by the badge that's still held up", bench.verdicts == [.expired], "\(bench.verdicts)")
        bench.see([codes.other])
        check("only by another", bench.verdicts.first == .genuine)
    }

    // MARK: The window

    private static func words(_ window: NSWindow?) -> String { PrintBench.words(in: window) }

    private static func checkWindow() async {
        let folder = Support.folder("DTVerifyCheck Window"), bench = Bench(), codes = bench.codes, keyFile = folder.appendingPathComponent("Next Door.dogtagskey")
        let picture = folder.appendingPathComponent("Card.png"), notes = folder.appendingPathComponent("Notes.txt")
        try? KeyFile.data(for: codes.strangers.key).write(to: keyFile)
        try? png(Support.scene([codes.forged])).write(to: picture)
        try? Data("x".utf8).write(to: notes)
        let controller = window(bench, choose: { _ in picture }, panels: KeyPanels(open: { _ in [keyFile] }, save: { _, _, _, _ in nil })), window = controller.window!, model = bench.model
        NSApp.activate(ignoringOtherApps: true)
        let isFront = await wait(3, until: { NSApp.isActive && window.isKeyWindow })
        if isFront {
            check("in front, the camera's on, and says so", await wait(until: { model.cameraState == .live && words(window).contains("Camera on") }), words(window))
            let other = SigningKeysWindowController(keys: bench.keys)
            other.showWindow(nil)
            other.window?.makeKeyAndOrderFront(nil)
            check("behind another window it's off", await wait(until: { model.cameraState == .paused && bench.isAllOff }), "\(model.cameraState)")
            check("and says that too", await wait(until: { words(window).contains("only on while this window is in front") && words(window).contains("Camera off") }), words(window))
            other.window?.close()
            window.makeKeyAndOrderFront(nil)
            check("and on again in front", await wait(until: { model.cameraState == .live }), "\(model.cameraState)")
            window.miniaturize(nil)
            check("in the Dock it's off", await wait(until: { !model.cameraState.isOn && bench.isAllOff }), "\(model.cameraState)")
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
            _ = await wait(5, until: { model.cameraState == .live })
        } else {
            print("DTVerifyCheck: another app was in front, so the window's own camera switch wasn't checked")
        }
        await model.check(typed: codes.genuine)
        let said = { words(window) }
        check("the answer is in words", await wait(until: { said().contains("Genuine") && said().contains("A-1042") && said().contains("Front Desk") && said().contains(CodeAnswer.compare) }), said())
        await model.check(typed: codes.unknown)
        check("an unknown key has its number, and Add Key", await wait(until: { said().contains(codes.strangers.key.id.description) && PrintBench.button("Add Key…", in: window) != nil }), said())
        controller.addKey()
        check("which asks about the file chosen", await wait(until: { window.attachedSheet.map { words($0).contains("compare this number") } == true }), words(window.attachedSheet))
        check("with the camera off behind it", await wait(until: { bench.isAllOff }))
        ControlDriver.control("Add Key", in: window.attachedSheet?.contentView)?.press()
        check("and then the code is genuine", await wait(until: { bench.verdicts == [.genuine] && said().contains("V-7") }), said())
        await FieldsCheck.wait { window.attachedSheet == nil }
        if isFront, NSApp.isActive { check("and the camera back on once the sheet has gone", await wait(until: { model.cameraState == .live }), "\(model.cameraState), key \(window.isKeyWindow)") }

        controller.pickPicture()
        check("a chosen picture is checked", await wait(until: { bench.verdicts == [.forged] && said().contains("Not Genuine") && said().contains("The code claims") }), said())
        check("and can be closed", PrintBench.button("Close Picture", in: window) != nil)
        model.clear()
        guard let frame = Support.dropFrame(in: window) else { return check("the window takes drops", false) }
        check("a dropped picture is checked", Support.drop([picture as NSURL], on: frame) && !model.isTarget)
        check("and answered", await wait(until: { bench.verdicts == [.forged] }))
        check("so is a picture that's no file", Support.drop([NSImage(cgImage: Support.scene([codes.expired]), size: .zero)], on: frame))
        check("and answered too", await wait(until: { bench.verdicts == [.expired] }), "\(bench.verdicts)")
        check("a dropped text", Support.drop([codes.plain as NSString], on: frame))
        check("is checked as if it were scanned", await wait(until: { bench.verdicts == [.notSigned] && said().contains(codes.plain) }), said())
        check("other files aren't taken", !Support.drop([notes as NSURL], on: frame))
        check("a key's file dropped here is added here", Support.drop([keyFile as NSURL], on: frame))
        check("after saying what it knows", await wait(until: { window.attachedSheet != nil }))
        if let button = Support.views(NSButton.self, in: window.attachedSheet?.contentView).first { button.performClick(nil) }
        await FieldsCheck.wait { window.attachedSheet == nil }
        await model.check(picture: png(Support.scene([codes.genuine, codes.plain])))
        check("codes beside the first are listed", await wait(until: { said().contains("1 other code beside it") && said().contains("Not Signed") && said().contains(codes.plain) }), said())
        window.close()
        check("closed, the camera's off", bench.isAllOff && model.shown == nil)
    }

    private static func checkClosing() async {
        weak var controller: VerifyWindowController?
        weak var model: VerifyModel?
        var bench: Bench? = Bench()
        do {
            let made = window(bench!)
            controller = made
            model = made.model
            await bench?.keys.load()
            try? await Task.sleep(for: .milliseconds(400))
            await made.model.check(typed: bench!.codes.genuine)
            try? await Task.sleep(for: .milliseconds(200))
            made.window?.close()
        }
        check("every camera that was on is off", bench?.isAllOff == true)
        bench = nil
        await FieldsCheck.endEvent()
        check("closed, the window and all it knew are let go", await wait(until: { controller == nil && model == nil }), "\(String(describing: controller)) \(String(describing: model))")
    }

    private static func checkUntouched() async {
        check("the real Keychain was never asked for anything", KeychainCalls.stoppedCount == 0)
        check("nothing was read before anything needed the keys", SigningKeys.shared.phase == .notAsked)
    }
}
#endif
