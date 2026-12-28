#if DEBUG
import AppKit
import DogTagsKit

/// Pictures of the sheets for Wallet passes, in every state they have. See `PassCheck`.
enum PassSnapshots {
    private typealias Support = SecurityCheckSupport

    private enum Screen: String, CaseIterable {
        case pass, passBack, passLower, passNew, passNobody, passProblems, passFull, passSmall
        case passCard, passCardTitle, passCardBack, passCardOlder, passCardSmall
        case certificates, certificatesOld, certificatesNone, certificatesRefused, password, passwordWrong, found, foundOld, help, helpLower
        case export, exportNone, exportMany, exportSmall, problems, oneProblem, cannotSign, stopped, nothing
    }

    static func take(_ names: String) async {
        let only = names.components(separatedBy: ",")
        for (name, isDark) in [("light", false), ("dark", true)] {
            NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            for screen in Screen.allCases where names == "all" || only.contains(screen.rawValue) { await picture(screen, "\(screen.rawValue)-\(name)") }
        }
    }

    private static func snapshot(_ window: NSWindow?, _ name: String) async {
        try? await Task.sleep(for: .milliseconds(700))
        Support.snapshot(window, name, for: "DTPassSnapshots")
    }

    /// Down to what's at the end of a sheet's longest part.
    private static func scrollDown(_ sheet: NSWindow?) {
        guard let scroll = Support.views(NSScrollView.self, in: sheet?.contentView).max(by: { $0.frame.height < $1.frame.height }), let content = scroll.documentView else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(content.frame.height - scroll.contentView.bounds.height, 0)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private static func picture(_ screen: Screen, _ name: String) async {
        let bench = PassCheck.bench(design(screen)), window = bench.window.window!, isSmall = [.passSmall, .passCardSmall, .exportSmall].contains(screen)
        window.setFrame(NSRect(origin: NSPoint(x: 80, y: 80), size: isSmall ? window.minSize : NSSize(width: 1_180, height: 860)), display: true)
        defer {
            // Whatever's still up, from the top down.
            var sheets = [window]
            while let next = sheets.last?.attachedSheet { sheets.append(next) }
            for (sheet, under) in zip(sheets.dropFirst(), sheets).reversed() { under.endSheet(sheet) }
            bench.end()
        }
        if screen.rawValue.hasPrefix("pass"), !screen.rawValue.hasPrefix("password") { return await pass(screen, name, in: bench) }
        if screen.rawValue.hasPrefix("help") {
            Task { await PassCertificateSheets.explain(on: window) }
            _ = await PassCheck.wait { window.attachedSheet != nil }
            try? await Task.sleep(for: .milliseconds(400))
            if screen == .helpLower { scrollDown(window.attachedSheet) }
            return await snapshot(window, name)
        }
        if screen.rawValue.hasPrefix("certificates") || [.password, .passwordWrong, .found, .foundOld].contains(screen) { return await certificate(screen, name, on: window) }
        await export(screen, name, in: bench)
    }

    private static func design(_ screen: Screen) -> BadgeDesign {
        switch screen {
        case .passNobody: return PassCheck.design([])
        case .passNew:
            var design = PassCheck.design()
            design.pass = nil
            // A card that doesn't say whose it is.
            design.front.layers[0].content = .text(TextContent(string: "CONTRACTOR", font: .bold.withSize(9), color: .white))
            return design
        case .passProblems:
            return PassCheck.design([["Ana Silva", "", "", "2020-01-31"], ["Bo Chen", "Kitchen", "E-002", ""]]) { pass, _ in
                pass.organization = ""
                pass.entries[1].words = "{Team}"
                pass.ink = RGBAColor(hex: "#2A7F88") ?? .white
            }
        case .passFull:
            return PassCheck.design { pass, _ in
                pass.entries = [WalletEntry(place: .corner, label: "Year", words: "2027"), WalletEntry(place: .corner, label: "Zone", words: "B"), WalletEntry(place: .main, label: "Name", words: "{Full Name}"),
                                WalletEntry(place: .below, label: "Department", words: "{Department}"), WalletEntry(place: .below, label: "Building", words: "North Hall, Second Floor"),
                                WalletEntry(place: .bottom, label: "Number", words: "{ID Number}"), WalletEntry(place: .bottom, label: "Good until", words: "{Expires}"),
                                WalletEntry(place: .bottom, label: "Too many", words: "This one has no room"), WalletEntry(place: .back, label: "Found this phone?", words: "Please hand it in at the front desk.")]
                pass.code = WalletCode(kind: .pdf417, words: "{ID Number} {Full Name}")
                pass.background = .white
                (pass.ink, pass.labelInk) = (.black, RGBAColor(hex: "#1F6F78") ?? .black)
            }
        case .passCard, .passCardBack, .passCardOlder, .passCardSmall: return PassCheck.cardDesign()
        case .passCardTitle:
            return PassCheck.cardDesign {
                $0.pass?.title = "Riverside"
                $0.pass?.entries.append(WalletEntry(place: .corner, label: "Zone", words: "B"))
            }
        case .exportMany: return PassCheck.design((1...240).map { ["Person \($0)", "Garden", "E-\($0)", "2028-06-30"] })
        default: return PassCheck.design()
        }
    }

    // MARK: Wallet Pass

    private static func pass(_ screen: Screen, _ name: String, in bench: FieldsCheck.Bench) async {
        let window = bench.window.window!
        bench.window.dtEditPass(nil)
        _ = await PassCheck.wait { PassCheck.has("Add Line", in: window.attachedSheet) }
        // The look at everybody comes a moment after.
        try? await Task.sleep(for: .milliseconds(500))
        if screen == .passBack { await PassCheck.press("Back", in: window.attachedSheet) }
        if screen == .passCardBack || screen == .passCardOlder {
            _ = await PassCheck.choose([screen == .passCardBack ? "Back" : "Front on Older iPhones"], from: "Side of the pass", in: window.attachedSheet)
        }
        if screen == .passLower || screen == .passProblems { scrollDown(window.attachedSheet) }
        await snapshot(window, name)
        if screen == .passProblems {
            if let scroll = Support.views(NSScrollView.self, in: window.attachedSheet?.contentView).max(by: { $0.frame.height < $1.frame.height }) { scroll.contentView.scroll(to: .zero) }
            await snapshot(window, "passProblemsTop" + name.dropFirst("passProblems".count))
        }
    }

    // MARK: Certificates

    private static func certificate(_ screen: Screen, _ name: String, on window: NSWindow) async {
        let good = PassCheck.certificate(), late = PassCheck.certificate("pass.org.example.volunteers", until: -40), wanted = screen == .foundOld ? late : good
        let isEmpty = ![.certificates, .certificatesOld].contains(screen), (certificates, store, _) = PassCheck.certificates(isEmpty ? [] : [good, late], chosen: nil, isTemporary: false)
        let folder = Support.folder("DTPassSnapshots"), file = folder.appendingPathComponent("Riverside Passes.p12")
        try? Data("one".utf8).write(to: file)
        store.setFile(Data("one".utf8), password: "", wanted, PassCheck.Signer(wanted.issuer))
        if screen == .passwordWrong { store.setFile(Data("one".utf8), password: "x", wanted, PassCheck.Signer(wanted.issuer)) }
        if screen == .certificatesRefused { store.refuse(.keychain(.locked)) }
        var panels = PassPanels.usual
        panels.certificate = { _ in file }
        Task { await PassCertificateSheets(certificates: certificates, panels: panels).choose(on: window) }
        _ = await PassCheck.wait { certificates.phase != .notAsked && certificates.phase != .loading && PassCheck.has("Use", in: window.attachedSheet) }
        guard let sheet = window.attachedSheet else { return }
        if screen == .certificatesOld {
            try? await Task.sleep(for: .milliseconds(300))
            Support.views(NSTableView.self, in: sheet.contentView).first?.selectRowIndexes([1], byExtendingSelection: false)
        }
        guard !screen.rawValue.hasPrefix("certificates") else { return await snapshot(window, name) }
        await PassCheck.press("Add from File…", in: sheet)
        _ = await PassCheck.wait { sheet.attachedSheet.map { PassCheck.fields(in: $0).count == 1 } == true }
        if screen != .password, let adding = sheet.attachedSheet {
            try? await Task.sleep(for: .milliseconds(300))
            PassCheck.enter(adding)
        }
        await snapshot(sheet, name)
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Export

    private static func export(_ screen: Screen, _ name: String, in bench: FieldsCheck.Bench) async {
        let window = bench.window.window!, run = bench.document.badgeRun(), all = run.design.data.records, (certificates, _, signers) = PassCheck.certificates([PassCheck.certificate()], chosen: screen == .exportNone ? nil : 0)
        let flow = PassExportFlow(badge: bench.window, certificates: certificates)
        switch screen {
        case .cannotSign:
            signers[0].fail(WalletPassError.refused)
            Task { await flow.export([all[0]], of: run, as: .files) }
        case .problems:
            let people = PassPeople(run), some = PassCheck.design([["Cy Diaz", "Garden", "", "2028-06-30"], ["Di Evans", "Garden", "E-004", "2020-06-30"], ["Ed Moss", "Kitchen", "E-005", ""]]), more = PassPeople(BadgeRun(design: some, assets: AssetStore()))
            let first = (try? await people.troubles(of: all, progress: WorkProgress(total: 3))) ?? []
            let second = (try? await more.troubles(of: some.data.records, progress: WorkProgress(total: 3))) ?? []
            Task { _ = await PassProblemsSheet.ask(on: window, people: first + second, total: 120) }
        case .oneProblem: Task { await flow.export([all[1]], of: run, as: .files) }
        case .stopped: Task { await PassExportFlow.stopped(WalletPassError.refused, written: 12, of: 240, in: URL(fileURLWithPath: "/Passes")).beginSheetModal(for: window) }
        case .nothing: Task { await PassExportFlow.nothingToExport().beginSheetModal(for: window) }
        default:
            bench.controller.showRecord(all[0].id)
            Task { await flow.start() }
        }
        _ = await PassCheck.wait { window.attachedSheet != nil }
        await snapshot(window, name)
    }
}
#endif
