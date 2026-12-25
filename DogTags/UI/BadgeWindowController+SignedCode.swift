import AppKit
import DogTagsKit
import SwiftUI

// Insert ▸ Signed Code…, and what signed codes need of the badge's window: the keys at hand before one is drawn, printed or exported, the
// card drawn again when keys come or go, and a question before an export leaves a code out.

extension BadgeWindowController {
    /// Checks the command's item; nil for items that aren't it.
    func validateSignedCodeItem(_ item: NSMenuItem) -> Bool? {
        item.action == #selector(BadgeCommands.dtInsertSignedCode(_:)) ? window?.attachedSheet == nil : nil
    }

    // MARK: Inserting

    /// A QR code of the badge's ID number, signed with the only key there is, or the one chosen. With none, one can be made there and then.
    @objc func dtInsertSignedCode(_ sender: Any?) {
        commandsFinishTyping()
        chooseSigningKey(button: "Insert") { [weak self] in self?.insertSignedCode(with: $0) }
    }

    /// Finds a key to sign with: the only one there is, or the one chosen. With none, or when it's to be new, one is made. `use` isn't
    /// told when it's canceled.
    func chooseSigningKey(isNew: Bool = false, button: String, _ use: @escaping (SigningKey) -> Void) {
        guard let window, window.attachedSheet == nil else { return }
        Task {
            guard await keysAreReady(), isBadgeOpen, window.attachedSheet == nil else { return }
            let keys = SigningKeys.shared, signers = keys.signers
            if isNew || signers.isEmpty {
                let unread = keys.troubles.isEmpty ? "" : " A key on this Mac couldn’t be read: see File ▸ Signing Keys."
                let reason = signers.isEmpty ? "To sign codes, this Mac needs a key. Its name says whose badges it’s for, and whoever checks them sees it.\(unread)" : nil
                await KeySheets(keys: keys).make(on: window, reason: reason, made: use)
            } else if signers.count == 1 {
                use(signers[0])
            } else {
                PhotoSheet.present(on: window, title: "Choose a Key") { close in ChooseKeySheet(signers: signers, button: button, choose: use, close: close) }
            }
        }
    }

    func insertSignedCode(with key: SigningKey) {
        guard isBadgeOpen else { return }
        commandsFinishTyping()
        let design = controller.design, data = design.data
        var barcode = BarcodeContent(symbology: .qr, value: data.usualBarcodeValue(for: .qr))
        // A badge with an expiry date has a code that expires with it.
        barcode.signing = CodeSigning(key: key.id, keyName: key.name, expires: data.usualExpiryField)
        // Sized for the person shown, or the first.
        let person = controller.shownRecord ?? data.records.first ?? data.exampleRecord()
        let safe = design.bounds.insetBy(dx: design.margins.safe, dy: design.margins.safe).size
        let size = barcode.usualSize(for: data.barcodeValue(barcode.value, for: person), within: CGSize(width: max(safe.width, 5), height: max(safe.height, 5)))
        let center = commandsCardCenter()
        // On the black panel, card printers print its squares sharp.
        let layer = Layer(name: "Signed Code", content: .barcode(barcode),
                          placement: Placement(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height), channel: .resinBlack)
        controller.insert([layer], actionName: "Insert Signed Code")
    }

    // MARK: The keys

    /// Reads the keys the first time a badge with a signed code is open, or gets one. Badges without any never ask for them.
    func readKeysIfNeeded() {
        guard SigningKeys.shared.phase == .notAsked, controller.design.hasSignedCodes else { return }
        Task { await SigningKeys.shared.load() }
    }

    /// Draws open badges with signed codes again: a key has come, gone or been renamed. The badges themselves don't change.
    static func redrawSignedCodes() {
        for case let badge as BadgeWindowController in NSApp.windows.map(\.windowController) where badge.isBadgeOpen && badge.controller.design.hasSignedCodes {
            badge.controller.notify(.content)
        }
    }

    /// Does something with the badge's codes once the keys are at hand: at once, when it has none signed or they already are. So a code is
    /// never called one that can't be signed because its key was still being read.
    func whenKeysAreReady(_ work: @escaping () -> Void) {
        guard controller.design.hasSignedCodes, !SigningKeys.shared.isReady else { return work() }
        Task { if await keysAreReady(orGoOn: true), isBadgeOpen { work() } }
    }

    /// Waits for the keys. When they're refused, says why, and asks to try again. With `orGoOn`, going on without them is a choice too:
    /// what can't be signed is asked about then.
    func keysAreReady(orGoOn: Bool = false) async -> Bool {
        let keys = SigningKeys.shared
        var isReady = await keys.load()
        while !isReady {
            guard case let .refused(error) = keys.phase else { return false }
            await printWaitForSheets()
            guard let window, isBadgeOpen, window.attachedSheet == nil else { return false }
            switch await Self.refusedQuestion(error, orGoOn: orGoOn).beginSheetModal(for: window) {
            case .alertFirstButtonReturn: isReady = await keys.tryAgain()
            case .alertThirdButtonReturn: isReady = true
            default: return false
            }
        }
        await printWaitForSheets()
        return true
    }

    static func refusedQuestion(_ error: KeyStoreError, orGoOn: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Your signing keys couldn’t be read."
        alert.informativeText = error.localizedDescription + (orGoOn ? "\n\nWithout them, signed codes are left off the badge." : "")
        alert.addButton(withTitle: "Try Again")
        alert.addButton(withTitle: "Cancel")
        if orGoOn { alert.addButton(withTitle: "Go On Without Them") }
        return alert
    }

    // MARK: Exporting

    /// Asks before an export leaves out codes that can't be signed. Unless it answers to go on, nothing is to be written: it was canceled,
    /// or someone's record is being shown instead.
    func askAboutSignedCodes(in run: BadgeRun, of records: [BadgeRecord], on sides: [SideKind]) async -> ProblemAnswer {
        guard let window, run.design.hasSignedCodes else { return .goOn }
        if records.isEmpty { return await askAboutUnsignedCodes(run.design.unsignedCodes(on: sides), on: window, for: .exporting) }
        await printWaitForSheets()
        // Only the codes are looked at, which is far quicker than whole badges.
        let codes = BadgeRun(design: run.design.withOnlySignedCodes, assets: run.assets, context: run.context), found: [RecordID: [RecordProblem]]
        do {
            found = try await OutputWork.run(records.count == 1 ? "Checking the badge…" : "Checking \(records.count.formatted()) badges…", total: records.count, on: window) {
                try await ProblemCheck.find(in: codes, records: records, printing: .init(), progress: $0)
            }
        } catch {
            return .cancel
        }
        let people = records.compactMap { record in
            // Ones that print too fine are there, for a screen or a printer that can.
            let problems = (found[record.id] ?? []).filter { if case .barcode = $0.kind { $0.matters(on: sides) } else { false } }
            return problems.isEmpty ? nil : PersonProblems(id: record.id, problems: problems)
        }
        guard !people.isEmpty else { return .goOn }
        await printWaitForSheets()
        guard isBadgeOpen, window.attachedSheet == nil else { return .cancel }
        let answer = await ProblemsSheet.ask(on: window, people: people, total: records.count, for: .exporting)
        if case let .show(person) = answer { showProblems(of: person) }
        await printWaitForSheets()
        return answer
    }
}

extension BadgeDesign {
    /// Whether any barcode on the card is to be signed.
    nonisolated var hasSignedCodes: Bool { sides.contains { self[$0].allLayers.contains { $0.barcode?.signing != nil } } }

    /// Whether a code that's to be signed can't be, on the design by itself or for anybody in it.
    nonisolated var leavesOutACode: Bool {
        guard hasSignedCodes else { return false }
        guard !data.records.isEmpty else { return !unsignedCodes().isEmpty }
        let codes = withOnlySignedCodes, context = ValueContext()
        return data.records.contains { codes.problems(for: $0, context: context).contains { if case .barcode = $0.kind { true } else { false } } }
    }

    /// The design with nothing on it but the codes to be signed, where they are.
    nonisolated var withOnlySignedCodes: BadgeDesign {
        func codes(_ layers: [Layer]) -> [Layer] {
            layers.compactMap { layer in
                guard case var .group(group) = layer.content else { return layer.barcode?.signing == nil ? nil : layer }
                group.layers = codes(group.layers)
                guard !group.layers.isEmpty else { return nil }
                var layer = layer
                layer.content = .group(group)
                return layer
            }
        }
        var design = self
        design.stripe = nil
        for side in design.sides { design[side].layers = codes(design[side].layers) }
        return design
    }
}
