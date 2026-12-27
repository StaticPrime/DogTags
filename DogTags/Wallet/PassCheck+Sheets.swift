#if DEBUG
import AppKit
import DogTagsKit

// The Wallet Pass sheet, and the ones about certificates, with the keys and clicks people use.

extension PassCheck {
    private static func opened(_ bench: FieldsCheck.Bench, _ control: String = "Add Line") async -> NSWindow? {
        // What's checked in it would be left out without a word.
        guard await wait(until: { has(control, in: bench.window.window?.attachedSheet) }) else {
            check("the Wallet Pass sheet opens", false, said(in: bench.window.window?.attachedSheet))
            return nil
        }
        return bench.window.window?.attachedSheet
    }

    /// Whatever can be used in a sheet has a name for VoiceOver to say.
    static func checkNames(_ name: String, in sheet: NSWindow?) {
        let roles = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXCheckBox", "AXRadioButton", "AXTextField", "AXColorWell"], used = ControlDriver.elements(in: sheet?.contentView).filter { roles.contains($0.role) }
        // The parts of a scroll bar are macOS's own.
        let nameless = used.filter { $0.name.isEmpty && !"\(Swift.type(of: $0.object))".contains("Scroller") }
        check("everything in \(name) has a name", !used.isEmpty && nameless.isEmpty, "\(nameless.map { "\($0.role) \(Swift.type(of: $0.object))" }) of \(used.count)")
    }

    static func escape(_ sheet: NSWindow) { FieldsCheck.press("\u{1B}", 53, in: sheet) }
    static func enter(_ sheet: NSWindow) { FieldsCheck.post("\r", 36, in: sheet) }
    /// The same just after a sheet's changed: its buttons learn their keys a moment after what it says is there, sooner than anybody presses one.
    private static func enterOnceReady(_ sheet: NSWindow) async {
        try? await Task.sleep(for: .milliseconds(200))
        enter(sheet)
    }

    static func checkSheet() async {
        var plain = design()
        plain.pass = nil
        let bench = bench(plain), window = bench.window.window!, before = bench.design, edit = bench.item(#selector(BadgeCommands.dtEditPass(_:))), export = bench.item(#selector(BadgeCommands.dtExportPasses(_:)))
        defer { bench.end() }
        func menu(_ item: NSMenuItem) -> String? { NSApp.mainMenu?.items.first { $0.submenu?.items.contains { $0.action == item.action } == true }?.submenu?.title }
        check("the commands are in the Card and File menus, and ready", menu(edit) == "Card" && menu(export) == "File" && bench.window.validateMenuItem(edit) && bench.window.validateMenuItem(export), "\(menu(edit) ?? "nil"), \(menu(export) ?? "nil")")
        bench.window.dtEditPass(nil)
        guard let sheet = await opened(bench) else { return check("Wallet Pass opens its sheet", false, "is the screen locked?") }
        check("Wallet Pass opens its sheet", true)
        check("both wait while it's up", !bench.window.validateMenuItem(edit) && !bench.window.validateMenuItem(export))
        check("nothing in it is kept for the next launch", !sheet.isRestorable)
        check("a badge that has no pass has none to remove", !has("Remove Wallet Pass", in: sheet))
        check("the organization's name comes from the card", await wait(until: { fields(in: sheet).first?.stringValue == "Riverside Community Center" }), "\(fields(in: sheet).map(\.stringValue))")
        let words = words(in: sheet)
        check("whose pass it is, is said, and that it's a likeness", words.contains("A picture of Ana Silva’s pass, about as Wallet will show it") && words.contains("Picture of the front of Ana Silva’s pass"), words)
        check("so is what a pass is and isn't, once", ["DogTags sends nothing.", "It doesn’t open doors that a card is held up to.", "replaces the one they have, once they open the new file", "they get a second pass beside the first"].allSatisfy { words.components(separatedBy: $0).count == 2 }, words)
        check("nothing asks for a name that's there", !words.contains("No pass can be made without it."))
        await type("", in: sheet, field: 0)
        check("without the organization's name, it says that no pass can be made", await wait(until: { Self.words(in: sheet).contains("Type your organization’s name. No pass can be made without it.") }), Self.words(in: sheet))
        await type("Somebody Else", in: sheet, field: 0)
        escape(sheet)
        check("Escape closes it", await wait(until: { window.attachedSheet == nil }))
        await FieldsCheck.endEvent()
        check("and changes nothing", bench.design == before && !bench.undo.canUndo)

        bench.window.dtEditPass(nil)
        guard let sheet = await opened(bench) else { return check("the sheet opens again", false) }
        await type("Harbor Museum", in: sheet, field: 0)
        await type("Volunteer badge", in: sheet, field: 1)
        let count = fields(in: sheet).count
        await press("Add Line", in: sheet)
        check("a line can be added", await wait(until: { fields(in: sheet).count == count + 2 }), "\(count) \(fields(in: sheet).count)")
        if let place = ControlDriver.control("Where Line goes", in: sheet.contentView) {
            let offered = await ControlDriver.choose(["Back"], from: place)
            check("and put anywhere on the pass", offered?.filter { !$0.isEmpty } == ["Top Corner", "Main", "Middle", "Bottom", "Back"], "\(String(describing: offered))")
        } else { check("there's a menu for where a line goes", false, ControlDriver.outline(of: sheet.contentView)) }
        // The words of the last line are the last field but the code's.
        let index = fields(in: sheet).lastIndex { $0.stringValue.isEmpty && $0.placeholderString == "{Full Name}" } ?? 0
        await type("Call --", in: sheet, field: index)
        check("a field goes in at the insertion point", FieldTyping.insert("{Department}", in: sheet))
        await press("Back", in: sheet)
        check("the picture has a back, with the new line on it", await wait(until: { Self.words(in: sheet).contains("Call --Front Desk") }), Self.words(in: sheet))
        enter(sheet)
        check("Return finishes", await wait(until: { window.attachedSheet == nil }))
        await FieldsCheck.endEvent()
        let pass = bench.design.pass
        check("the badge has the pass", pass?.organization == "Harbor Museum" && pass?.summary == "Volunteer badge" && pass?.entries.last?.words == "Call --{Department}" && pass?.entries.last?.place == .back, "\(String(describing: pass))")
        check("in one undo step", bench.undo.undoActionName == "Set Up Wallet Pass")
        bench.undo.undo()
        check("which undo takes back whole", bench.design == before && !bench.undo.canUndo)
        bench.undo.redo()
        await FieldsCheck.endEvent()

        let after = bench.design
        bench.window.dtEditPass(nil)
        if let sheet = await opened(bench) {
            check("opened again, it has what was kept", fields(in: sheet).first?.stringValue == "Harbor Museum")
            enter(sheet)
        }
        _ = await wait { window.attachedSheet == nil }
        await FieldsCheck.endEvent()
        check("and with nothing changed changes nothing", bench.design == after)
        bench.window.dtEditPass(nil)
        if let sheet = await opened(bench) {
            let forever = "Without a date, people’s passes are good forever."
            check("a pass that doesn't run out is said to be good forever", await wait(until: { Self.words(in: sheet).contains(forever) }), Self.words(in: sheet))
            var offered = await choose(["Expires"], from: "Good until", in: sheet)
            check("one that does isn't", await wait(until: { !Self.words(in: sheet).contains(forever) }), "\(String(describing: offered))")
            offered = await choose(["It Doesn’t Run Out"], from: "Good until", in: sheet)
            check("and it can be again", await wait(until: { Self.words(in: sheet).contains(forever) }), "\(String(describing: offered))")
            escape(sheet)
        }
        _ = await wait { window.attachedSheet == nil }

        // A logo from a file, by the panel's stand-in.
        let folder = Support.folder("DTPassCheckLogo"), file = folder.appendingPathComponent("Logo.png"), usual = PassPanels.usual
        try? NSBitmapImageRep(cgImage: SyntheticPerson.picture(width: 900, height: 300)).representation(using: .png, properties: [:])?.write(to: file)
        PassPanels.usual.logo = { _ in file }
        bench.window.dtEditPass(nil)
        if let sheet = await opened(bench) {
            let offered = await choose(["Choose File…"], from: "Logo: none", in: sheet)
            check("the logo's menu has None and a file", offered?.contains("None") == true && offered?.contains("Choose File…") == true, "\(String(describing: offered))")
            check("the logo's shown", await wait(until: { has("Logo: chosen", in: sheet) }), ControlDriver.outline(of: sheet.contentView))
            check("the badge hasn't got it yet", bench.design == after)
            enter(sheet)
        }
        _ = await wait { window.attachedSheet == nil }
        await FieldsCheck.endEvent()
        PassPanels.usual = usual
        let logo = bench.design.pass?.logo
        check("Done puts the logo in the badge's file", logo.flatMap { bench.controller.assets[$0] } != nil && bench.undo.undoActionName == "Change Wallet Pass", "\(String(describing: logo))")
        try? FileManager.default.removeItem(at: folder)

        let whole = bench.design
        bench.window.dtEditPass(nil)
        check("a badge with a pass can lose it", await press("Remove Wallet Pass", in: await opened(bench)))
        _ = await wait { window.attachedSheet == nil }
        await FieldsCheck.endEvent()
        check("in one undo step", bench.design.pass == nil && bench.undo.undoActionName == "Remove Wallet Pass")
        bench.undo.undo()
        check("which comes back", bench.design == whole)
        // A badge with a pass is a file like any other.
        let read = (try? BadgeFile.write(whole, assets: bench.controller.assets)).flatMap { try? BadgeFile.read($0) }
        check("the badge's file has the pass and its logo", read?.design.pass == whole.pass && logo.flatMap { read?.assets[$0] } != nil)
    }

    /// The smallest window there is, light and dark, and what VoiceOver finds.
    static func checkSmallWindow() async {
        let bench = bench(), window = bench.window.window!
        defer { bench.end() }
        window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: true)
        for isDark in [false, true] {
            window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            bench.window.dtEditPass(nil)
            guard let sheet = await opened(bench) else { return check("the sheet opens in a small window", false) }
            check("the sheet's inside the smallest window", window.frame.insetBy(dx: -1, dy: -1).contains(sheet.frame), "\(sheet.frame) in \(window.frame)")
            check("with Done and Cancel in it", has("Done", in: sheet) && has("Cancel", in: sheet))
            checkNames("the pass sheet", in: sheet)
            escape(sheet)
            _ = await wait { window.attachedSheet == nil }
        }
    }

    // MARK: Choosing a certificate

    static func checkChoosing() async {
        let bench = bench(), window = bench.window.window!
        defer { bench.end() }
        let good = certificate(), old = certificate("pass.org.example.old", until: -2), (certificates, store, _) = certificates([old, good], chosen: nil)
        let sheets = PassCertificateSheets(certificates: certificates)
        var chosen: PassCertificate?, isOver = false
        func choose() async -> NSWindow? {
            (chosen, isOver) = (nil, false)
            Task {
                chosen = await sheets.choose(on: window)
                isOver = true
            }
            if await !wait(until: { has("Use", in: window.attachedSheet) }) { check("the sheet to choose one opens", false, said(in: window.attachedSheet)) }
            return window.attachedSheet
        }
        check("the Keychain isn't looked through before", store.readCount == 0)
        guard let sheet = await choose() else { return check("Choose a Certificate opens", false) }
        check("the certificates are listed", await wait(until: { Support.views(NSTableView.self, in: sheet.contentView).first?.numberOfRows == 2 }) && store.readCount == 1)
        var words = ""
        _ = await wait(5) {
            words = Self.words(in: sheet)
            return words.contains("Ran out on")
        }
        check("with who they're for, and how long", words.contains("pass.org.example.badge") && words.contains("Riverside Community Center, team ABCDE12345") && words.contains("Good until") && words.contains("Ran out on"), words)
        checkNames("Choose a Certificate", in: sheet)
        check("the only good one is chosen to begin with", await wait(until: { Support.views(NSTableView.self, in: sheet.contentView).first?.selectedRow == 0 }))
        Support.views(NSTableView.self, in: sheet.contentView).first?.selectRowIndexes([1], byExtendingSelection: false)
        check("one that has run out says so", await wait(until: { Self.words(in: sheet).contains("Get a new one from Apple") }), Self.words(in: sheet))
        enter(sheet)
        try? await Task.sleep(for: .milliseconds(300))
        check("and can't be used", window.attachedSheet === sheet && !isOver && certificates.chosen == nil)
        Support.views(NSTableView.self, in: sheet.contentView).first?.selectRowIndexes([0], byExtendingSelection: false)
        try? await Task.sleep(for: .milliseconds(200))
        enter(sheet)
        check("Return uses the good one", await wait(until: { isOver }) && chosen == good && certificates.chosen == good)
        if let sheet = await choose() {
            escape(sheet)
            check("Escape chooses nothing else", await wait(until: { isOver }) && chosen == nil && certificates.chosen == good)
        }

        // How to get one.
        if let sheet = await choose() {
            await press("How to Get One…", in: sheet)
            _ = await wait { sheet.attachedSheet != nil }
            let help = Self.words(in: sheet.attachedSheet)
            check("it says how to get one, in Apple's order", ["Apple charges for it every year", "Pass Type ID", "Certificate Assistant", ".p12", "usually good for a year", "DogTags can’t tell that one has been", "Apple may have changed"].allSatisfy(help.contains), help)
            if let help = sheet.attachedSheet { escape(help) }
            check("Escape closes that and no more", await wait(until: { sheet.attachedSheet == nil }) && window.attachedSheet === sheet)
            escape(sheet)
            _ = await wait { isOver }
        }

        // None, and a Keychain that says no.
        store.take(good.id)
        store.take(old.id)
        if let sheet = await choose() {
            check("with none, it says so", await wait(until: { Self.words(in: sheet).contains("No certificates for passes") }), Self.words(in: sheet))
            escape(sheet)
            _ = await wait { isOver }
        }
        store.refuse(.keychain(.locked))
        if let sheet = await choose() {
            check("a locked Keychain is said to be", await wait(until: { Self.words(in: sheet).contains("The Keychain is locked") }), Self.words(in: sheet))
            store.refuse(nil)
            await press("Try Again", in: sheet)
            check("and can be tried again", await wait(until: { Self.words(in: sheet).contains("No certificates for passes") }))
            escape(sheet)
            _ = await wait { isOver }
        }
    }

    static func checkAdding() async {
        let bench = bench(), window = bench.window.window!, folder = Support.folder("DTPassCheckAdd"), file = folder.appendingPathComponent("Passes.p12"), old = folder.appendingPathComponent("Old.p12"), text = folder.appendingPathComponent("Text.p12")
        defer {
            bench.end()
            try? FileManager.default.removeItem(at: folder)
        }
        let known = certificate("pass.org.example.kept"), late = certificate("pass.org.example.late", until: -5), (certificates, store, _) = certificates([], chosen: nil)
        store.setFile(Data("one".utf8), password: "open sesame", known, Signer(known.issuer))
        store.setFile(Data("two".utf8), password: "", late, Signer(late.issuer))
        try? Data("one".utf8).write(to: file)
        try? Data("two".utf8).write(to: old)
        try? Data("neither".utf8).write(to: text)
        var picked: URL? = file, asked = 0, chosen: PassCertificate?
        var panels = PassPanels.usual
        panels.certificate = { _ in
            asked += 1
            return picked
        }
        Task { chosen = await PassCertificateSheets(certificates: certificates, panels: panels).choose(on: window) }
        guard await wait(until: { Self.words(in: window.attachedSheet).contains("No certificates for passes") }), let sheet = window.attachedSheet else { return check("Choose a Certificate opens", false) }
        /// Opens the sheet that asks for the picked file's password.
        func add() async -> NSWindow? {
            await press("Add from File…", in: sheet)
            guard await wait(until: { sheet.attachedSheet.map { fields(in: $0).count == 1 } == true }) else {
                check("the sheet for a file's password opens", false, said(in: sheet.attachedSheet))
                return nil
            }
            return sheet.attachedSheet
        }
        guard let adding = await add() else { return check("a file's password is asked for", false) }
        checkNames("the sheet for a password", in: adding)
        check("a file's password is asked for, hidden", fields(in: adding).first is NSSecureTextField && asked == 1)
        await type("open says me", in: adding, field: 0)
        enter(adding)
        check("a wrong one can be typed again", await wait(until: { Self.words(in: adding).contains("That isn’t the file’s password.") }) && fields(in: adding).count == 1, Self.words(in: adding))
        await type("open sesame", in: adding, field: 0)
        enter(adding)
        check("the right one says who it's for", await wait(until: { Self.words(in: adding).contains("pass.org.example.kept") }), Self.words(in: adding))
        check("and what becomes of it, before anything's kept", (try? store.certificates())?.isEmpty == true && Self.words(in: adding).contains("kept until DogTags quits"), Self.words(in: adding))
        check("the password isn't on screen any more", await wait(until: { fields(in: adding).isEmpty }))
        check("and undo has nothing of it", adding.undoManager?.canUndo != true && window.undoManager?.canUndo != true && !bench.undo.canUndo, "\(adding.undoManager?.undoActionName ?? "nil")")
        await enterOnceReady(adding)
        check("then it's kept", await wait(until: { sheet.attachedSheet == nil }) && (try? store.certificates()) == [known])
        check("and chosen in the list", await wait(until: { Support.views(NSTableView.self, in: sheet.contentView).first?.selectedRow == 0 }))

        // The same file again, one that's run out, something else, and none.
        if let adding = await add() {
            await type("open sesame", in: adding, field: 0)
            enter(adding)
            check("one that's there already says so", await wait(until: { Self.words(in: adding).contains("in the Keychain already") }))
            await enterOnceReady(adding)
            _ = await wait { sheet.attachedSheet == nil }
            check("and isn't there twice", (try? store.certificates()) == [known])
        }
        picked = old
        if let adding = await add() {
            enter(adding)
            check("one that has run out says so, and isn't kept", await wait(until: { Self.words(in: adding).contains("It ran out on") }))
            enter(adding)
            try? await Task.sleep(for: .milliseconds(300))
            check("whatever's pressed", sheet.attachedSheet === adding && (try? store.certificates()) == [known])
            escape(adding)
            _ = await wait { sheet.attachedSheet == nil }
        }
        picked = text
        if let adding = await add() {
            await type("x", in: adding, field: 0)
            enter(adding)
            check("something that's no certificate is said to be", await wait(until: { Self.words(in: adding).contains("isn’t a certificate file") }), Self.words(in: adding))
            escape(adding)
            _ = await wait { sheet.attachedSheet == nil }
        }
        picked = folder.appendingPathComponent("Gone.p12")
        await press("Add from File…", in: sheet)
        check("a file that's gone is said to be", await answer("couldn’t be added", .alertFirstButtonReturn, on: sheet))
        picked = nil
        let before = asked
        await press("Add from File…", in: sheet)
        check("no file is no trouble", await wait(until: { asked == before + 1 }) && sheet.attachedSheet == nil)
        enter(sheet)
        check("the new one signs from now on", await wait(until: { chosen == known }) && certificates.chosen == known)
        // What's said where it's the Keychain.
        let (lasting, lastingStore, _) = Self.certificates([], chosen: nil, isTemporary: false)
        lastingStore.setFile(Data("one".utf8), password: "", known, Signer(known.issuer))
        picked = file
        let adds = Task { await PassCertificateSheets(certificates: lasting, panels: panels).add(on: window) }
        if await wait(until: { fields(in: window.attachedSheet).count == 1 }), let adding = window.attachedSheet {
            enter(adding)
            check("everything in the file goes in the Keychain, and it says so", await wait(until: { Self.words(in: adding).contains("puts everything in the file in your login Keychain") }), Self.words(in: adding))
            escape(adding)
        } else { check("the sheet for a file's password opens over a window", false) }
        check("canceled, nothing's added", await adds.value == nil && (try? lastingStore.certificates())?.isEmpty == true)
        let model = AddCertificateModel(certificates: certificates, file: Data("one".utf8), name: "x")
        model.password = "open sesame"
        await model.look()
        model.forget()
        check("a closed sheet has forgotten the password", model.password.isEmpty && model.found != nil)
    }
}
#endif
