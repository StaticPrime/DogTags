#if DEBUG
import AppKit
import DogTagsKit

// Export Wallet Passes, from the question to the files, and every way it can end.

extension PassCheck {
    /// A place for files, and what the panels were asked.
    final class Desk {
        let folder: URL
        var file: URL?
        var givesFolder = true
        private(set) var asked: [String] = []
        init(_ name: String) { folder = Support.folder(name) }

        var panels: PassPanels {
            var panels = PassPanels.usual
            panels.file = { name, type, _ in
                self.asked.append("\(name) \(type.identifier)")
                return self.file
            }
            panels.folder = { count, _ in
                self.asked.append("folder for \(count)")
                return self.givesFolder ? self.folder : nil
            }
            return panels
        }
        var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
        func data(_ name: String) -> Data { (try? Data(contentsOf: folder.appendingPathComponent(name))) ?? Data() }
        /// Whether a file is a whole pass, as far as this can tell: its archive has an end, and everything Wallet looks for.
        func isWhole(_ name: String) -> Bool {
            let data = data(name)
            return data.starts(with: Array("PK\u{3}\u{4}".utf8)) && ["pass.json", "manifest.json", "signature", "icon.png"].allSatisfy { data.range(of: Data($0.utf8)) != nil }
                && data.range(of: Data("PK\u{5}\u{6}".utf8), options: .backwards) != nil
        }
        func empty() {
            for name in names { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            asked = []
        }
        func putAway() { try? FileManager.default.removeItem(at: folder) }
    }

    /// Text of an alert or a sheet.
    static func said(in sheet: NSWindow?) -> String {
        guard let sheet else { return "" }
        return (Support.views(NSTextField.self, in: sheet.contentView).map(\.stringValue) + [words(in: sheet)]).joined(separator: "\n")
    }

    /// Answers the question on a window, once it's the one that's expected.
    static func answer(_ words: String, _ response: NSApplication.ModalResponse, on window: NSWindow) async -> Bool {
        guard await wait(until: { window.attachedSheet.map { $0.contentViewController == nil && said(in: $0).contains(words) } == true }), let alert = window.attachedSheet else { return false }
        window.endSheet(alert, returnCode: response)
        return await wait { window.attachedSheet !== alert }
    }

    // MARK: What's asked

    static func checkAsking() async {
        // From the menu, with nothing set up.
        var plain = design()
        plain.pass = nil
        let none = bench(plain)
        none.window.dtExportPasses(nil)
        check("with no pass, it asks to say what's on it first", await answer("First say what’s on the pass.", .alertFirstButtonReturn, on: none.window.window!))
        check("and opens the sheet that does", await wait(until: { has("Add Line", in: none.window.window?.attachedSheet) }))
        if let sheet = none.window.window?.attachedSheet { escape(sheet) }
        _ = await wait { none.window.window?.attachedSheet == nil }
        none.end()
        let empty = bench(design([]))
        empty.window.dtExportPasses(nil)
        check("with nobody, it says so", await answer("There’s nobody to make a pass for.", .alertFirstButtonReturn, on: empty.window.window!))
        empty.end()

        let bench = bench(), run = bench.document.badgeRun(), records = bench.design.data.records
        defer { bench.end() }
        let (certificates, store, _) = certificates([certificate(), certificate("pass.org.example.old", until: -1)])
        let model = ExportPassesModel(run: run, shown: records[1].id, certificates: certificates)
        check("everybody, to begin with", model.choice == .all && model.records.count == 3 && model.title(.all) == "All (3)" && model.canExport)
        model.choice = .shown
        check("or the one on the card", model.records.map(\.id) == [records[1].id] && model.title(.shown) == "Only Bo Chen" && !model.offersBundle)
        model.choice = .selected
        check("with nobody selected there's nothing to export", model.records.isEmpty && !model.canExport)
        check("without anybody on the card, that isn't offered", ExportPassesModel(run: run, shown: nil, certificates: certificates).choices == [.all, .selected])
        bench.controller.selectRecords([records[0].id, records[2].id])
        let some = ExportPassesModel(run: bench.document.badgeRun(), shown: nil, certificates: certificates)
        check("several that are selected are chosen to begin with", some.choice == .selected && some.records.map(\.id) == [records[0].id, records[2].id])
        some.saving = .bundle
        check("a few can go in one file", some.offersBundle && some.saving == .bundle)
        let many = ExportPassesModel(run: BadgeRun(design: design((0...WalletPassBundle.mostPasses).map { ["P\($0)", "", "\($0)", "2028-01-01"] }), assets: AssetStore()), shown: nil, certificates: certificates)
        many.saving = .bundle
        many.choice = .all
        check("but no more than go in one", !many.offersBundle && many.saving == .files)
        check("nobody looked in the Keychain for any of that", store.readCount == 0 && certificates.phase == .notAsked)

        // The sheet itself, with no certificate chosen yet.
        let (fresh, _, signers) = Self.certificates([certificate()], chosen: nil), window = bench.window.window!, desk = Desk("DTPassCheckAsking")
        defer { desk.putAway() }
        bench.controller.selectRecords([])
        bench.controller.showRecord(records[0].id)
        await FieldsCheck.endEvent()
        bench.undo.removeAllActions()
        Task { await PassExportFlow(badge: bench.window, certificates: fresh, panels: desk.panels).start() }
        guard await wait(until: { has("Export…", in: window.attachedSheet) }), let sheet = window.attachedSheet else { return check("Export Wallet Passes asks first", false, said(in: window.attachedSheet)) }
        let words = words(in: sheet)
        check("Export Wallet Passes asks first", words.contains("No certificate chosen") && fresh.phase == .notAsked, words)
        checkNames("Export Wallet Passes", in: sheet)
        check("and says that nobody's tried one on a phone", words.contains("Nobody has yet opened a pass from DogTags"), words)
        enter(sheet)
        try? await Task.sleep(for: .milliseconds(300))
        check("nothing's exported without a certificate", window.attachedSheet === sheet && desk.asked.isEmpty)
        await press("Choose a Certificate", in: sheet)
        _ = await wait { Support.views(NSTableView.self, in: sheet.attachedSheet?.contentView).first?.selectedRow == 0 }
        if let choosing = sheet.attachedSheet { enter(choosing) }
        check("one's chosen from there", await wait(until: { sheet.attachedSheet == nil && fresh.chosen != nil }))
        check("and shown", await wait(until: { Self.words(in: sheet).contains("pass.org.example.badge") }), Self.words(in: sheet))
        var offered: [String]?
        if let whose = ControlDriver.control("Passes", in: sheet.contentView) { offered = await ControlDriver.choose(["Only Ana Silva"], from: whose) }
        check("the one on the card is offered by name", offered == ["All (3)", "Selected (0)", "Only Ana Silva"], "\(String(describing: offered)) \(ControlDriver.outline(of: sheet.contentView))")
        desk.file = desk.folder.appendingPathComponent("Ana.pkpass")
        enter(sheet)
        check("then the one pass is exported", await wait(until: { desk.names == ["Ana.pkpass"] }) && desk.isWhole("Ana.pkpass") && signers[0].count == 2, "\(desk.names) \(signers[0].count) \(said(in: window.attachedSheet))")
        check("under the person's name, as a pass", desk.asked == ["Ana Silva.pkpass \(WalletPassFile.typeIdentifier)"], "\(desk.asked)")
        check("the badge is as it was", !bench.undo.canUndo)
    }

    // MARK: Writing

    static func checkExport() async {
        let bench = bench(withoutPhotos()), window = bench.window.window!, desk = Desk("DTPassCheckExport"), run = bench.document.badgeRun(), all = bench.design.data.records
        defer {
            desk.putAway()
            bench.end()
        }
        let (certificates, _, signers) = certificates([certificate()])
        let flow = PassExportFlow(badge: bench.window, certificates: certificates, panels: desk.panels)
        await flow.export(all, of: run, as: .files)
        check("a file for each, named after them", desk.names == ["Ana Silva 2.pkpass", "Ana Silva.pkpass", "Bo Chen.pkpass"] && desk.asked == ["folder for 3"], "\(desk.names) \(desk.asked) \(said(in: window.attachedSheet))")
        check("each whole, and signed", desk.names.allSatisfy(desk.isWhole) && signers[0].count == 4, "\(signers[0].count)")
        check("nothing's said when all went well", window.attachedSheet == nil)

        // Files that are there already.
        for name in desk.names { try? FileManager.default.removeItem(at: desk.folder.appendingPathComponent(name)) }
        for name in ["bo chen.PKPASS", "Ana Silva.pkpass"] { try? Data("mine".utf8).write(to: desk.folder.appendingPathComponent(name)) }
        try? Data("other".utf8).write(to: desk.folder.appendingPathComponent("Notes.txt"))
        var work = Task { await flow.export([all[0], all[1]], of: run, as: .files) }
        check("files that are there are asked about", await answer("2 of the 2 files already exist", .alertSecondButtonReturn, on: window))
        await work.value
        check("and left alone unless that's wanted", desk.data("Ana Silva.pkpass") == Data("mine".utf8))
        work = Task { await flow.export([all[0], all[1]], of: run, as: .files) }
        check("asked again the next time", await answer("already exist", .alertFirstButtonReturn, on: window))
        await work.value
        check("and replaced when it is", desk.isWhole("Ana Silva.pkpass") && desk.data("Notes.txt") == Data("other".utf8))

        // A folder that files can be put in, and that doesn't say what's there, as a drop box is.
        for name in desk.names { try? FileManager.default.removeItem(at: desk.folder.appendingPathComponent(name)) }
        try? Data("mine".utf8).write(to: desk.folder.appendingPathComponent("Bo Chen.pkpass"))
        try? FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: desk.folder.path)
        work = Task { await flow.export([all[0], all[1]], of: run, as: .files) }
        check("files are asked about in a folder that can't be looked into", await wait(5) { said(in: window.attachedSheet).contains("already exist") }, said(in: window.attachedSheet))
        if let alert = window.attachedSheet { window.endSheet(alert, returnCode: .alertSecondButtonReturn) }
        await work.value
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: desk.folder.path)
        check("and left alone there too", desk.data("Bo Chen.pkpass") == Data("mine".utf8))

        // One file with all of them.
        desk.empty()
        desk.file = desk.folder.appendingPathComponent("Badge.pkpasses")
        await flow.export(all, of: run, as: .bundle)
        let bundle = desk.data("Badge.pkpasses")
        check("several go in one file", desk.names == ["Badge.pkpasses"] && desk.asked.first?.hasSuffix(".pkpasses \(WalletPassBundle.typeIdentifier)") == true && bundle.starts(with: Array("PK".utf8))
              && ["Ana Silva.pkpass", "Bo Chen.pkpass", "Ana Silva 2.pkpass"].allSatisfy { bundle.range(of: Data($0.utf8)) != nil }, "\(desk.names) \(desk.asked) \(said(in: window.attachedSheet))")
        // Canceled panels.
        desk.empty()
        (desk.file, desk.givesFolder) = (nil, false)
        await flow.export(all, of: run, as: .bundle)
        await flow.export(all, of: run, as: .files)
        await flow.export([all[0]], of: run, as: .files)
        check("canceled, nothing's written and nothing's said", desk.names.isEmpty && desk.asked.count == 3 && window.attachedSheet == nil, "\(desk.asked)")

        // The same person, the same pass: Wallet knows it by the record.
        let made = Locked([String]())
        let counting = PassExporter(run: run, records: all, signer: PassSigner(signers[0])) { record, design, assets, signer, context in
            made.withLock { $0.append(record.id.uuidString) }
            return try PassExporter.usual(record, design, assets, signer, context)
        }
        try? await counting.writeFiles(to: desk.folder, progress: WorkProgress(total: 3))
        check("each is made for its own person, once", made.withLock { $0.sorted() } == all.map(\.id.uuidString).sorted())
        // A folder that can't be written in.
        desk.empty()
        desk.givesFolder = true
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: desk.folder.path)
        work = Task { await flow.export(all, of: run, as: .files) }
        check("a folder that takes no files is said to be", await answer("Not every pass could be exported.", .alertFirstButtonReturn, on: window))
        await work.value
        desk.file = desk.folder.appendingPathComponent("Ana.pkpass")
        work = Task { await flow.export([all[0]], of: run, as: .files) }
        check("so is a file that can't be", await answer("The pass couldn’t be exported.", .alertFirstButtonReturn, on: window))
        await work.value
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: desk.folder.path)
        check("and nothing's left of either", desk.names.isEmpty, "\(desk.names)")
    }

    // MARK: People with problems

    static func checkProblems() async {
        let bench = bench(design([["Ana Silva", "Front Desk", "E-001", "2028-06-30"], ["Bo Chen", "Kitchen", "E-002", "2028-06-30"], ["Cy Diaz", "Garden", "", "2028-06-30"]])), window = bench.window.window!, desk = Desk("DTPassCheckProblems")
        defer {
            desk.putAway()
            bench.end()
        }
        let run = bench.document.badgeRun(), all = run.design.data.records, (certificates, _, _) = certificates([certificate()]), flow = PassExportFlow(badge: bench.window, certificates: certificates, panels: desk.panels)
        /// Exports some people and presses a button of the sheet about them.
        func export(_ people: [BadgeRecord], pressing button: String) async -> (words: String, buttons: [String]) {
            desk.empty()
            let work = Task { await flow.export(people, of: run, as: .files) }
            _ = await wait { has("Show Record", in: window.attachedSheet) }
            let sheet = window.attachedSheet, words = await settledWords(in: sheet), buttons = ["Leave Them Out", "Leave It Out", "Export Anyway"].filter { has($0, in: sheet) }
            await press(button, in: sheet)
            await work.value
            return (words, buttons)
        }
        func place(_ name: String, in words: String) -> String.Index { words.range(of: name)?.lowerBound ?? words.endIndex }
        var (words, buttons) = await export(all, pressing: "Leave Them Out")
        check("people with problems are listed first, the worst at the top", words.contains("1 of these 3 passes can’t be made.") && place("Cy Diaz’s Wallet pass", in: words) < place("Bo Chen has no photo", in: words), words)
        check("and can all be left out", buttons == ["Leave Them Out", "Export Anyway"] && desk.asked == ["Ana Silva.pkpass \(WalletPassFile.typeIdentifier)"], "\(buttons) \(desk.asked)")
        (words, buttons) = await export(all, pressing: "Export Anyway")
        check("or only those who can't have one", desk.names == ["Ana Silva.pkpass", "Bo Chen.pkpass"], "\(desk.names)")
        check("which it says", words.contains("Whoever can’t have a pass is left out either way."), words)
        (words, buttons) = await export([all[1]], pressing: "Cancel")
        check("a single one with a problem can go on, or not", buttons == ["Export Anyway"] && desk.asked.isEmpty && words.contains("This pass isn’t as it was meant."), "\(buttons) \(words)")
        check("and nobody's said to be left out", words.contains("or export the pass as it is.") && !words.contains("left out") && !words.contains("There’s something wrong"), words)
        (words, buttons) = await export([all[2]], pressing: "Cancel")
        check("a single one that can't be made can't", buttons.isEmpty && words.contains("This pass can’t be made."), "\(buttons)")
        (words, buttons) = await export([all[0], all[1]], pressing: "Leave It Out")
        check("one of two is it", buttons == ["Leave It Out", "Export Anyway"] && desk.asked == ["Ana Silva.pkpass \(WalletPassFile.typeIdentifier)"], "\(buttons) \(desk.asked)")
        _ = await export(all, pressing: "Show Record")
        check("the record can be shown instead", bench.controller.shownRecord?.id == all[2].id && desk.asked.isEmpty)
    }

    // MARK: Certificates that don't sign

    static func checkRefusals() async {
        let bench = bench(withoutPhotos()), window = bench.window.window!, desk = Desk("DTPassCheckRefusals"), run = bench.document.badgeRun(), all = run.design.data.records
        defer {
            desk.putAway()
            bench.end()
        }
        func flow(_ certificates: PassCertificates) -> PassExportFlow { PassExportFlow(badge: bench.window, certificates: certificates, panels: desk.panels) }
        // It's been taken out of the Keychain since it was chosen, and there's another.
        let gone = certificate(), other = certificate("pass.org.example.other"), (certificates, store, signers) = certificates([gone, other])
        store.take(gone.id)
        var work = Task { await flow(certificates).export(all, of: run, as: .files) }
        check("a certificate that's gone is said to be", await answer("isn’t in this Mac’s Keychain any more", .alertFirstButtonReturn, on: window))
        _ = await wait { Support.views(NSTableView.self, in: window.attachedSheet?.contentView).first?.selectedRow == 0 }
        if let sheet = window.attachedSheet { enter(sheet) }
        await work.value
        check("another can be chosen there and then, and the export goes on", certificates.chosen == other && desk.names.count == 3 && signers[1].count == 4 && signers[0].count == 0, "\(desk.names)")

        // It runs out between choosing it and signing with it.
        desk.empty()
        signers[1].fail(WalletPassError.certificateExpired(Date(timeIntervalSinceNow: -60)))
        work = Task { await flow(certificates).export(all, of: run, as: .files) }
        check("one that has run out is said to have", await answer("The certificate ran out on", .alertSecondButtonReturn, on: window))
        await work.value
        check("before anybody's asked where the files go", desk.asked.isEmpty && desk.names.isEmpty)
        signers[1].fail(WalletPassError.badCertificate("This isn’t a Pass Type ID certificate."))
        work = Task { await flow(certificates).export(all, of: run, as: .files) }
        check("so is one of another kind", await answer("This isn’t a Pass Type ID certificate.", .alertSecondButtonReturn, on: window))
        await work.value

        // Another's chosen in another badge's window, while this one's still asking about somebody.
        let mine = certificate(), theirs = certificate("pass.org.example.theirs"), (shared, _, both) = Self.certificates([mine, theirs])
        desk.empty()
        let asking = BadgeRun(design: design(), assets: assets())
        work = Task { await flow(shared).export(asking.records(.all), of: asking, as: .files) }
        guard await wait(until: { has("Export Anyway", in: window.attachedSheet) }) else { return check("it asks about somebody first", false, said(in: window.attachedSheet)) }
        shared.choose(theirs)
        await press("Export Anyway", in: window.attachedSheet)
        await work.value
        check("passes are signed with the one that was shown", desk.names.count == 3 && both[0].count == 4 && both[1].count == 0, "\(desk.names) \(both.map(\.count))")
        desk.empty()

        // Somebody says no, and then yes.
        signers[1].fail(WalletPassError.refused)
        work = Task { await flow(certificates).export(all, of: run, as: .files) }
        check("a no to macOS's question is said to be", await answer("macOS didn’t let DogTags use the certificate’s private key", .alertFirstButtonReturn, on: window))
        check("and asked again if they like", await wait(until: { said(in: window.attachedSheet).contains("The certificate can’t sign passes.") }))
        signers[1].fail(nil)
        check("then it goes on", await answer("The certificate can’t sign passes.", .alertFirstButtonReturn, on: window))
        await work.value
        check("with everybody's", desk.names.count == 3, "\(desk.names)")

        // A certificate that's shown to have run out before it's asked for.
        let (late, untouched, _) = Self.certificates([certificate(until: -1)]), model = ExportPassesModel(run: run, shown: nil, certificates: late)
        check("one that's known to have run out can't be exported with", !model.canExport && model.certificateProblem?.contains("ran out") == true && untouched.readCount == 0)
        // A code signed with a key that isn't here.
        var signed = withoutPhotos()
        signed.pass?.code?.signing = CodeSigning(key: SigningKeyring().makeKey(named: "Elsewhere").id, keyName: "Elsewhere")
        await SigningKeys.shared.load()
        desk.empty()
        work = Task { await flow(certificates).export(signed.data.records, of: BadgeRun(design: signed, assets: AssetStore()), as: .files) }
        check("a code whose key isn't here keeps a pass from being made", await wait(until: { said(in: window.attachedSheet).contains("3 of these 3 passes can’t be made.") }), said(in: window.attachedSheet))
        await press("Cancel", in: window.attachedSheet)
        await work.value
        check("and nothing's written", desk.asked.isEmpty)
    }

    // MARK: Stopping

    static func checkStopping() async {
        let people = (1...40).map { ["Person \($0)", "Garden", "E-\($0)", "2028-06-30"] }, bench = bench(withoutPhotos(people)), window = bench.window.window!, desk = Desk("DTPassCheckStopping"), patience = OutputWork.patience
        defer {
            OutputWork.patience = patience
            desk.putAway()
            bench.end()
        }
        OutputWork.patience = .milliseconds(20)
        let run = bench.document.badgeRun(), all = run.design.data.records, (certificates, _, signers) = certificates([certificate()])
        let slow: PassMaking = { record, design, assets, signer, context in
            Thread.sleep(forTimeInterval: 0.3)
            return try PassExporter.usual(record, design, assets, signer, context)
        }
        func flow(_ make: @escaping PassMaking) -> PassExportFlow { PassExportFlow(badge: bench.window, certificates: certificates, panels: desk.panels, make: make) }
        var work = Task { await flow(slow).export(all, of: run, as: .files) }
        check("a long export shows how far it's come", await wait(until: { words(in: window.attachedSheet).contains("Making 40 passes…") }))
        _ = await wait { desk.names.count >= 2 }
        await press("Cancel", in: window.attachedSheet)
        check("stopped, it says what's there", await wait(until: { said(in: window.attachedSheet).contains("The export was stopped.") }), said(in: window.attachedSheet))
        let words = said(in: window.attachedSheet), count = desk.names.count
        check("as many as it says", words.contains("\(count) of 40 passes are in “DTPassCheckStopping”.") && count < 40, "\(words) \(count)")
        check("each of them whole", desk.names.allSatisfy(desk.isWhole))
        _ = await answer("stopped", .alertFirstButtonReturn, on: window)
        await work.value
        try? await Task.sleep(for: .milliseconds(600))
        check("and no more come after", desk.names.count == count, "\(count) \(desk.names.count)")

        // One file with several, stopped part of the way: there's nothing.
        desk.empty()
        desk.file = desk.folder.appendingPathComponent("Badge.pkpasses")
        work = Task { await flow(slow).export(Array(all.prefix(10)), of: run, as: .bundle) }
        _ = await wait { Self.words(in: window.attachedSheet).contains("Making 10 passes…") }
        await press("Cancel", in: window.attachedSheet)
        await work.value
        check("one file that's stopped is no file", desk.names.isEmpty && window.attachedSheet == nil, "\(desk.names)")
        let old = Data("mine".utf8)
        try? old.write(to: desk.folder.appendingPathComponent("Badge.pkpasses"))
        work = Task { await flow(slow).export(Array(all.prefix(10)), of: run, as: .bundle) }
        _ = await wait { Self.words(in: window.attachedSheet).contains("Making 10 passes…") }
        await press("Cancel", in: window.attachedSheet)
        await work.value
        check("and one that was there before is as it was", desk.data("Badge.pkpasses") == old)

        // The certificate's taken away meanwhile, or macOS says no.
        desk.empty()
        signers[0].fail(WalletPassError.refused, after: 6)
        work = Task { await flow(PassExporter.usual).export(all, of: run, as: .files) }
        check("a refusal part of the way ends it", await wait(until: { said(in: window.attachedSheet).contains("Not every pass could be exported.") }), said(in: window.attachedSheet))
        let refusal = said(in: window.attachedSheet)
        check("with why, and what's there", refusal.contains("macOS didn’t let DogTags use") && refusal.contains("\(desk.names.count) of 40 passes") && desk.names.count <= 5 && desk.names.allSatisfy(desk.isWhole), "\(refusal) \(desk.names.count)")
        _ = await answer("Not every pass", .alertFirstButtonReturn, on: window)
        await work.value
        signers[0].fail(nil)
        // One person's that can't be made after all.
        struct Broken: LocalizedError { var errorDescription: String? { "Something broke." } }
        let fourth = all[3].id
        let broken: PassMaking = { record, design, assets, signer, context in
            if record.id == fourth { throw Broken() }
            return try PassExporter.usual(record, design, assets, signer, context)
        }
        desk.empty()
        work = Task { await flow(broken).export(all, of: run, as: .files) }
        check("one that fails says whose it was", await answer("Person 4: Something broke.", .alertFirstButtonReturn, on: window))
        await work.value
    }

    /// Somebody who says no isn't asked again for everyone else.
    static func checkSignerAsksOnce() {
        final class Asked: WalletSigning, @unchecked Sendable {
            let issuer = WalletIssuer(passType: "pass.org.example.badge", team: "ABCDE12345"), count = Locked(0)
            func signature(for manifest: Data, on date: Date) throws -> Data {
                count.withLock { $0 += 1 }
                throw WalletPassError.refused
            }
        }
        let asked = Asked(), signer = PassSigner(asked), refused = Locked(0)
        DispatchQueue.concurrentPerform(iterations: 50) { _ in
            do { _ = try signer.signature(for: Data(), on: Date()) } catch WalletPassError.refused { refused.withLock { $0 += 1 } } catch {}
        }
        check("macOS asks once, however many passes there are", asked.count.withLock { $0 } == 1 && refused.withLock { $0 } == 50 && signer.hasFailed)
    }

    // MARK: Many

    static func checkMany() async {
        checkSignerAsksOnce()
        let count = 2_000, people = (1...count).map { ["Person \($0)", "Garden", "E-\($0)", "2028-06-30"] }
        let bench = bench(withoutPhotos(people)), window = bench.window.window!, desk = Desk("DTPassCheckMany"), run = bench.document.badgeRun()
        defer {
            desk.putAway()
            bench.end()
        }
        let (certificates, _, signers) = certificates([certificate()]), size = 256 * 1024, held = Locked((now: 0, most: 0))
        // Each as large as one with a big photo, so there's half a gigabyte of them in all.
        let large: PassMaking = { record, design, assets, signer, context in
            held.withLock { ($0.now, $0.most) = ($0.now + 1, max($0.most, $0.now + 1)) }
            defer { held.withLock { $0.now -= 1 } }
            var pass = try PassExporter.usual(record, design, assets, signer, context)
            pass.append(Data(repeating: 7, count: size))
            return pass
        }
        let flow = PassExportFlow(badge: bench.window, certificates: certificates, panels: desk.panels, make: large)
        let before = footprint(), start = Date(), highest = Locked(0)
        let watch = Task.detached {
            while !Task.isCancelled {
                let now = PassCheck.footprint()
                highest.withLock { $0 = max($0, now) }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        await flow.export(bench.design.data.records, of: run, as: .files)
        watch.cancel()
        let grown = (highest.withLock { $0 } - before) / 1_048_576, seconds = Date().timeIntervalSince(start)
        check("\(count.formatted()) people's are all there", desk.names.count == count && signers[0].count == count + 1, "\(desk.names.count) \(said(in: window.attachedSheet))")
        check("a few at a time", held.withLock { $0.most } <= PictureWork.parallelism * 2, "\(held.withLock { $0.most })")
        check("without holding them all", grown < 200, "\(grown) MB more")
        print(String(format: "DTPassCheck: 2,000 passes in %.1f s, %d MB more", seconds, grown))
    }

    /// How much memory the app has, as Activity Monitor counts it.
    nonisolated static func footprint() -> Int {
        var info = task_vm_info_data_t(), size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size) } }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}
#endif
