import AppKit
import DogTagsKit
import SwiftUI
import UniformTypeIdentifiers

// Card ▸ Wallet Pass…, and File ▸ Export Wallet Passes….

extension BadgeWindowController {
    /// What's on people's Wallet passes, in a sheet. Done, or Remove, is one undo step.
    @objc func dtEditPass(_ sender: Any?) {
        commandsFinishTyping()
        guard let window, window.attachedSheet == nil else { return }
        // Anything typed in a panel goes to the badge first.
        window.makeFirstResponder(canvas)
        let model = WalletPassSheetModel(design: controller.design, shown: controller.shownRecord, assets: controller.assets)
        // The keys for signed codes are read only for a badge that has one.
        if model.offersSigning, !SigningKeys.shared.isReady { Task { await SigningKeys.shared.load() } }
        WalletPassSheet.present(on: window, model: model) { [weak self] removes in
            guard let controller = self?.controller else { return }
            guard !removes else { return controller.perform("Remove Wallet Pass") { $0.pass = nil } }
            // A logo goes in the badge's file only now that it's wanted.
            var pass = model.result
            if let logo = model.newLogo { pass.logo = controller.addAsset(logo, fileExtension: "png") }
            controller.perform(model.actionName) { $0.pass = pass }
        }
    }

    /// Makes people's passes, signed, as files to give them.
    @objc func dtExportPasses(_ sender: Any?) {
        commandsFinishTyping()
        guard let window, window.attachedSheet == nil else { return }
        window.makeFirstResponder(canvas)
        Task { await PassExportFlow(badge: self).start() }
    }
}

/// An export of passes, from the first question to the last word about it.
struct PassExportFlow {
    let badge: BadgeWindowController
    var certificates = PassCertificates.shared
    var panels = PassPanels.usual
    var make: PassMaking = PassExporter.usual

    /// The badge's window, once nothing else is on it; nil when it's been closed, or somebody's begun something else there.
    private func freeWindow() async -> NSWindow? {
        await badge.printWaitForSheets()
        guard badge.isBadgeOpen, let window = badge.window, window.attachedSheet == nil else { return nil }
        return window
    }

    func start() async {
        guard let window = await freeWindow(), let run = badge.badgeDocument?.badgeRun() else { return }
        guard run.design.pass != nil else {
            if await Self.nothingToExport().beginSheetModal(for: window) == .alertFirstButtonReturn, await freeWindow() != nil { badge.dtEditPass(nil) }
            return
        }
        guard run.hasRecords else { return _ = await Self.nobodyToExport().beginSheetModal(for: window) }
        let model = ExportPassesModel(run: run, shown: badge.controller.shownRecord?.id, certificates: certificates)
        guard await ExportPassesSheet.ask(on: window, model: model, sheets: PassCertificateSheets(certificates: certificates, panels: panels)) else { return }
        await export(model.records, of: run, as: model.saving)
    }

    func export(_ chosen: [BadgeRecord], of run: BadgeRun, as saving: PassSaving) async {
        // The one the sheet showed: another badge's window can choose another while this one's still asking.
        let certificate = certificates.chosen
        // A code that's signed, on the pass or on the card it shows, can't be made until its key is read.
        if run.design.passNeedsKeys, !SigningKeys.shared.isReady { guard await badge.keysAreReady() else { return } }
        guard let records = await withoutTrouble(chosen, in: run), !records.isEmpty else { return }
        guard let signer = await signer(certificate, on: run.context.date) else { return }
        guard let window = await freeWindow() else { return }
        let exporter = PassExporter(run: run, records: records, signer: signer, make: make)
        if records.count == 1 {
            guard let url = await panels.file(exporter.files[0], .dogTagsWalletPass, window) else { return }
            await write(exporter, to: url) { try await $0.writeOne(to: url, progress: $1) }
        } else if saving == .bundle {
            let name = "\(BadgeExport.baseName(of: badge.badgeDocument)).\(WalletPassBundle.fileExtension)"
            guard let url = await panels.file(name, .dogTagsWalletPasses, window) else { return }
            await write(exporter, to: url) { try await $0.writeBundle(to: url, progress: $1) }
        } else {
            guard let folder = await panels.folder(records.count, window) else { return }
            await writeFiles(exporter, to: folder)
        }
    }

    /// Looks at everybody's pass before anything's written, and asks about those with something wrong. Nil when it's not to go on.
    private func withoutTrouble(_ records: [BadgeRecord], in run: BadgeRun) async -> [BadgeRecord]? {
        guard let window = await freeWindow() else { return nil }
        let people = PassPeople(run), troubles: [PersonProblems]
        do {
            troubles = try await OutputWork.run(records.count == 1 ? "Checking the pass…" : "Checking \(records.count.formatted()) passes…", total: records.count, on: window) {
                try await people.troubles(of: records, progress: $0)
            }
        } catch { return nil }
        guard !troubles.isEmpty else { return records }
        guard let window = await freeWindow() else { return nil }
        let out: Set<RecordID>
        switch await PassProblemsSheet.ask(on: window, people: troubles, total: records.count) {
        case .leaveOut: out = Set(troubles.map(\.id))
        case .exportAnyway: out = Set(troubles.filter(\.keepsPassFromBeingMade).map(\.id))
        case let .show(person):
            badge.showProblems(of: person)
            return nil
        case .cancel: return nil
        }
        return records.filter { !out.contains($0.id) }
    }

    /// What signs, tried out already. Asks what to do when it can't, before anybody's asked where to put files that wouldn't come.
    private func signer(_ chosen: PassCertificate?, on date: Date) async -> PassSigner? {
        var chosen = chosen
        while let certificate = chosen {
            do { return try await certificates.signer(for: certificate, on: date) } catch {
                guard let window = await freeWindow() else { return nil }
                let isWorthAnotherTry = Self.isRefusal(error)
                guard await Self.cannotSign(error, isWorthAnotherTry: isWorthAnotherTry).beginSheetModal(for: window) == .alertFirstButtonReturn else { return nil }
                if isWorthAnotherTry { continue }
                guard let window = await freeWindow() else { return nil }
                chosen = await PassCertificateSheets(certificates: certificates, panels: panels).choose(on: window)
            }
        }
        return nil
    }

    /// Whether macOS or the person said no, which they may not the next time.
    private static func isRefusal(_ error: any Error) -> Bool {
        switch error {
        case WalletPassError.refused, PassCertificateError.keychain: true
        default: false
        }
    }

    // MARK: Writing

    private static func title(_ count: Int) -> String { count == 1 ? "Making the pass…" : "Making \(count.formatted()) passes…" }

    /// Writes one file, which is there whole at the end or not at all.
    private func write(_ exporter: PassExporter, to url: URL, _ work: @escaping @Sendable (PassExporter, WorkProgress) async throws -> Void) async {
        guard let window = await freeWindow() else { return }
        do {
            try await OutputWork.run(Self.title(exporter.records.count), total: exporter.records.count, on: window) { try await work(exporter, $0) }
            finished(exporter.records.count)
        } catch is CancellationError {
        } catch {
            await tell(Self.failed(error, count: exporter.records.count))
        }
    }

    private func writeFiles(_ exporter: PassExporter, to folder: URL) async {
        guard let window = await freeWindow() else { return }
        let existing = await Task.detached { exporter.existing(in: folder) }.value, total = exporter.files.count
        if !existing.isEmpty {
            guard await BadgeWindowController.replaceQuestion(existing, of: total, in: folder).beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
        }
        guard let window = await freeWindow() else { return }
        let counted = WorkProgress(total: total)
        do {
            try await OutputWork.run(Self.title(total), total: total, on: window) { progress in
                // Counted twice: the sheet's count goes with the sheet.
                defer { counted.add(progress.done) }
                try await exporter.writeFiles(to: folder, progress: progress)
            }
            finished(total)
        } catch {
            await tell(Self.stopped(error, written: counted.done, of: total, in: folder))
        }
    }

    private func finished(_ count: Int) {
        AccessibilityNotification.Announcement(count == 1 ? "The pass is exported" : "\(count.formatted()) passes are exported").post()
    }

    /// It's always said: after another sheet, and in a window of its own when the badge has been closed.
    private func tell(_ alert: NSAlert) async {
        await badge.printWaitForSheets()
        if badge.isBadgeOpen, let window = badge.window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    // MARK: What's said

    static func nothingToExport() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "First say what’s on the pass."
        alert.informativeText = "This badge doesn’t have a Wallet pass yet."
        alert.addButton(withTitle: "Wallet Pass…")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    static func nobodyToExport() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "There’s nobody to make a pass for."
        alert.informativeText = "Each pass is one person’s. Add people under Records, or import them from a spreadsheet."
        alert.addButton(withTitle: "OK")
        return alert
    }

    static func cannotSign(_ error: any Error, isWorthAnotherTry: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The certificate can’t sign passes."
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: isWorthAnotherTry ? "Try Again" : "Choose Another…")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    static func failed(_ error: any Error, count: Int) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = count == 1 ? "The pass couldn’t be exported." : "The passes couldn’t be exported."
        alert.informativeText = "\(error.localizedDescription) No file was saved."
        return alert
    }

    static func stopped(_ error: any Error, written: Int, of total: Int, in folder: URL) -> NSAlert {
        let alert = NSAlert(), wasCanceled = error is CancellationError
        alert.alertStyle = wasCanceled ? .informational : .warning
        alert.messageText = wasCanceled ? "The export was stopped." : "Not every pass could be exported."
        let left = written == 0 ? "No files were saved." : "\(written.formatted()) of \(total.formatted()) passes are in “\(folder.lastPathComponent)”."
        alert.informativeText = wasCanceled ? left : "\(error.localizedDescription) \(left)"
        return alert
    }
}

extension UTType {
    /// A pass for Apple Wallet, and Apple's file with several.
    static let dogTagsWalletPass = UTType(WalletPassFile.typeIdentifier) ?? UTType(filenameExtension: WalletPassFile.fileExtension, conformingTo: .data) ?? .data
    static let dogTagsWalletPasses = UTType(WalletPassBundle.typeIdentifier) ?? UTType(filenameExtension: WalletPassBundle.fileExtension, conformingTo: .data) ?? .data
}
