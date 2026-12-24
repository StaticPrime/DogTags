#if DEBUG
import AppKit
import DogTagsKit
import ImageIO
import UniformTypeIdentifiers

/// `-DTDocumentCheck YES` checks the badge document through AppKit's own document code, with files only in the app's
/// temporary folder (under `DocumentCheck/`): the names untitled badges and their duplicates get; Save As and reading
/// the file back; a file read off the main thread; the warning about pictures that couldn't be read (once as the file
/// opens, not again when it's opened again, and once more after Revert); a badge whose records are damaged, which opens as
/// a new badge and leaves the file alone; one from a newer version, which does too; damaged files, which mustn't open; and
/// that saving finishes the text being typed while autosaving leaves it alone. It prints a `DTDocumentCheck:` line for each
/// check, closes what it opened, and the app exits 1 if any check failed. (Run it from `OutputDebug`, with
/// `-ShowsSplash NO` to start sooner.)
enum DocumentCheck {
    private static var failures = 0

    private static func check(_ passed: Bool, _ what: String) {
        if !passed { failures += 1 }
        print("DTDocumentCheck: \(passed ? "ok" : "FAILED") \(what)")
    }

    /// Runs the checks. Returns whether every one passed.
    static func run() async -> Bool {
        let documents = NSDocumentController.shared
        // The untitled badge DogTags opens with would number the ones made here.
        for document in documents.documents { document.close() }
        // Someone may have left a badge of their own unsaved.
        let leftBefore = autosavedBadges()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DocumentCheck", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var assets = AssetStore()
        let firstPicture = assets.add(picture(red: 0.9), fileExtension: "png")
        let secondPicture = assets.add(picture(red: 0.1), fileExtension: "png")
        var design = BadgeDesign.blank()
        design.front.layers = [pictureLayer("First", firstPicture, x: 5), pictureLayer("Second", secondPicture, x: 40)]
        design.guides = [Guide(axis: .vertical, position: 20)]

        await checkNames(design: design, assets: assets)
        let url = folder.appendingPathComponent("Round Trip.dogtags")
        await checkSaveAndRead(design: design, assets: assets, to: url)
        await checkMissingPictures(design: design, assets: AssetStore(files: [firstPicture: assets[firstPicture] ?? Data()]),
                                   at: folder.appendingPathComponent("Missing Pictures.dogtags"))
        await checkDamagedRecords(in: folder)
        await checkNewerFile(in: folder)
        await checkDamagedFiles(from: url, in: folder)
        await checkSaving(url)
        await checkLargeBadge(in: folder)

        for document in documents.documents { document.close() }
        await pause(0.3)
        let left = autosavedBadges().subtracting(leftBefore)
        check(left.isEmpty, "nothing is left in Autosave Information (\(left.sorted()))")
        print("DTDocumentCheck: " + (failures == 0 ? "passed" : "FAILED \(failures) check(s)"))
        return failures == 0
    }

    /// The badges macOS is keeping that were never saved.
    private static func autosavedBadges() -> Set<String> {
        let names = FileManager.default.urls(for: .autosavedInformationDirectory, in: .userDomainMask).first
            .flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
        return Set(names.filter { $0.hasSuffix(".\(BadgeFile.fileExtension)") })
    }

    // MARK: Names

    /// Untitled badges are "Untitled Badge", "Untitled Badge 2"…, and a duplicate is named after what it copies.
    private static func checkNames(design: BadgeDesign, assets: AssetStore) async {
        let documents = NSDocumentController.shared
        let first = BadgeDocument(design: design, assets: assets)
        documents.addDocument(first)
        let second = BadgeDocument(design: design, assets: assets)
        documents.addDocument(second)
        let names = [first.displayName ?? "", second.displayName ?? ""]
        check(names == ["Untitled Badge", "Untitled Badge 2"], "untitled badges are named \(names)")
        check(first.undoManager?.canUndo == false && !first.isDocumentEdited, "a badge made from a design has nothing to undo")
        do {
            let copy = try first.duplicate()
            let name = copy.displayName ?? ""
            check(name.hasPrefix("Untitled Badge") && !name.contains("Badge Badge"), "a duplicate of \(names[0]) is named “\(name)”")
            copy.close()
        } catch {
            check(false, "Duplicate: \(error.localizedDescription)")
        }
        first.close()
        second.close()

        // A badge saved under the name an untitled one is offered, and then duplicated.
        let saved = BadgeDocument(design: design, assets: assets)
        documents.addDocument(saved)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DocumentCheck/Untitled Badge.dogtags")
        let error = await save(saved, to: url, .saveAsOperation)
        do {
            let copy = try saved.duplicate()
            let name = copy.displayName ?? ""
            check(error == nil && name == "Untitled Badge copy", "a duplicate of the saved “Untitled Badge.dogtags” is named “\(name)”")
            copy.close()
        } catch {
            check(false, "Duplicate: \(error.localizedDescription)")
        }
        saved.close()
    }

    // MARK: Saving and reading

    private static func checkSaveAndRead(design: BadgeDesign, assets: AssetStore, to url: URL) async {
        let documents = NSDocumentController.shared
        let document = BadgeDocument(design: design, assets: assets)
        documents.addDocument(document)
        let error = await save(document, to: url, .saveAsOperation)
        check(error == nil && document.fileURL?.path == url.path, "Save As writes “\(url.lastPathComponent)” \(error?.localizedDescription ?? "")")
        let reread = try? documents.makeDocument(withContentsOf: url, ofType: BadgeFile.typeIdentifier) as? BadgeDocument
        check(reread?.design == design && reread?.assets == assets, "the file reads back as the same design and pictures")
        check(reread?.undoManager?.canUndo == false && reread?.isDocumentEdited == false, "a badge just read has nothing to undo")

        // A read off the main thread is kept until the window is made.
        guard let data = try? Data(contentsOf: url) else { return check(false, "the saved file can't be read") }
        let background = BadgeDocument()
        let thrown: String? = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                do {
                    try background.read(from: data, ofType: BadgeFile.typeIdentifier)
                    continuation.resume(returning: nil)
                } catch {
                    continuation.resume(returning: error.localizedDescription)
                }
            }
        }
        check(thrown == nil && background.design == .blank(), "a file read off the main thread waits for the main thread")
        background.makeWindowControllers()
        check(background.design == design && background.assets == assets && background.windowControllers.count == 1,
              "…and is in place once the window is made")
        background.close()
        document.close()
    }

    // MARK: Missing pictures

    private static func checkMissingPictures(design: BadgeDesign, assets: AssetStore, at url: URL) async {
        guard let data = try? BadgeFile.write(design, assets: assets), (try? data.write(to: url)) != nil else {
            return check(false, "the badge with a missing picture couldn't be written")
        }
        let opened = await open(url)
        guard let document = opened.document, let window = document.windowControllers.first?.window else {
            return check(false, "the badge with a missing picture didn't open: \(opened.error ?? "")")
        }
        await pause(0.8)
        check(warnings(on: window) == ["A picture in this badge couldn’t be read."], "opening warns about the missing picture: \(warnings(on: window))")
        check(document.undoManager?.canUndo == false && !document.isDocumentEdited, "…with nothing to undo")
        dismissSheets(on: window)
        await pause(0.6)
        check(warnings(on: window).isEmpty, "…once")

        let again = await open(url)
        check(again.document === document && again.wasOpen, "opening the same file again brings its window forward")
        await pause(0.6)
        check(warnings(on: window).isEmpty, "…without warning again")

        do {
            try document.revert(toContentsOf: url, ofType: BadgeFile.typeIdentifier)
        } catch {
            check(false, "Revert: \(error.localizedDescription)")
        }
        await pause(0.8)
        check(warnings(on: window) == ["A picture in this badge couldn’t be read."], "Revert warns again: \(warnings(on: window))")
        dismissSheets(on: window)
        await pause(0.6)
        check(warnings(on: window).isEmpty, "…once")
        document.close()
    }

    // MARK: Damaged records

    /// A badge whose records can't be read opens as a new badge, so saving can't write over what's left of them.
    private static func checkDamagedRecords(in folder: URL) async {
        let url = folder.appendingPathComponent("Damaged Records.dogtags")
        let name = DataField(name: "Full Name")
        var design = BadgeDesign.blank()
        design.data = BadgeData(fields: [name], records: (1...40).map { BadgeRecord(values: [name.id: "Person \($0)"]) })
        guard var file = try? BadgeFile.write(design, assets: AssetStore(), includesPreview: false),
              let entry = file.range(of: Data("records/records.json".utf8)) else {
            return check(false, "the badge with records couldn't be written")
        }
        // The entry's compressed bytes start after its name.
        for offset in entry.upperBound + 8 ..< entry.upperBound + 24 { file[offset] ^= 0x5A }
        guard (try? file.write(to: url)) != nil else { return check(false, "the badge with damaged records couldn't be written") }
        let opened = await open(url)
        guard let document = opened.document, let window = document.windowControllers.first?.window else {
            return check(false, "the badge with damaged records didn't open: \(opened.error ?? "")")
        }
        await pause(0.8)
        check(warnings(on: window) == ["Some of this badge’s records or print history couldn’t be read."], "damaged records are told about: \(warnings(on: window))")
        check(document.fileURL == nil && document.isDocumentEdited, "…and the badge is a new one, not the file's")
        check(document.design.data.fields == [name] && document.design.data.records.isEmpty, "…with its fields")
        dismissSheets(on: window)
        await pause(0.6)
        check((try? Data(contentsOf: url)) == file, "…and the file is as it was")
        document.updateChangeCount(.changeCleared)
        document.close()
    }

    // MARK: A newer version's file

    /// A badge from a newer version opens as a new badge, so autosaving can't write over what this version doesn't know of it.
    private static func checkNewerFile(in folder: URL) async {
        let url = folder.appendingPathComponent("Newer.dogtags"), design = BadgeDesign.blank()
        guard let plain = try? JSONEncoder().encode(design), var object = try? JSONSerialization.jsonObject(with: plain) as? [String: Any] else {
            return check(false, "the newer badge couldn't be made")
        }
        object["formatVersion"] = BadgeDesign.formatVersion + 1
        object["hologram"] = ["pattern": "waves"]
        guard let json = try? JSONSerialization.data(withJSONObject: object) else { return check(false, "the newer badge couldn't be made") }
        let file = archive(name: "badge.json", holding: json)
        guard (try? file.write(to: url)) != nil else { return check(false, "the newer badge couldn't be written") }
        let opened = await open(url)
        guard let document = opened.document, let window = document.windowControllers.first?.window else {
            return check(false, "the newer badge didn't open: \(opened.error ?? "")")
        }
        await pause(0.8)
        let said = window.sheets.flatMap { texts(in: $0.contentView) }
        check(said.contains("This badge was made with a newer version of DogTags."), "a newer version's badge is told about: \(said)")
        check(document.fileURL == nil && document.isDocumentEdited && document.design == design, "…and opens as a new badge with what's known of it")
        dismissSheets(on: window)
        await pause(0.6)
        check((try? Data(contentsOf: url)) == file, "…and the file is as it was")
        document.updateChangeCount(.changeCleared)
        document.close()
    }

    /// A ZIP archive with one file in it, not compressed.
    private static func archive(name: String, holding contents: Data) -> Data {
        var crc = UInt32.max
        for byte in contents {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        func bytes(_ value: Int, _ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
        // Version, flags, method, time, date, CRC, the two sizes, the name's length and the extra field's: the same in both headers.
        let common = bytes(20, 2) + bytes(0, 2) + bytes(0, 2) + bytes(0, 2) + bytes(0x21, 2) + bytes(Int(~crc), 4) + bytes(contents.count, 4)
            + bytes(contents.count, 4) + bytes(name.utf8.count, 2) + bytes(0, 2)
        let entry = bytes(0x0403_4B50, 4) + common + Data(name.utf8) + contents
        let directory = bytes(0x0201_4B50, 4) + bytes(20, 2) + common + bytes(0, 14) + Data(name.utf8)
        return entry + directory + bytes(0x0605_4B50, 4) + bytes(0, 4) + bytes(1, 2) + bytes(1, 2) + bytes(directory.count, 4) + bytes(entry.count, 4) + bytes(0, 2)
    }

    // MARK: Damaged files

    private static func checkDamagedFiles(from url: URL, in folder: URL) async {
        guard let badge = try? Data(contentsOf: url) else { return check(false, "no badge to damage") }
        var scrambled = badge
        // The design is the first entry: its compressed bytes start after the 30-byte header and its 10-byte name.
        for offset in 48..<56 where offset < scrambled.count { scrambled[offset] ^= 0x5A }
        let renamed = badge.replacing(Data("badge.json".utf8), with: Data("other.json".utf8))
        let notABadge = "The file isn’t a DogTags badge.", damagedBadge = "The badge is damaged."
        let damaged: [(String, Data, String)] = [
            ("an empty file", Data(), notABadge),
            ("a file that isn't a ZIP archive", Data("This isn’t a badge.".utf8), notABadge),
            ("a ZIP archive with no design in it", renamed, notABadge),
            ("a badge whose design is scrambled", scrambled, damagedBadge),
            ("a badge cut off before its design ends", badge.prefix(60), damagedBadge),
        ]
        let documents = NSDocumentController.shared
        for (index, (what, data, reason)) in damaged.enumerated() {
            let file = folder.appendingPathComponent("Damaged \(index + 1).dogtags")
            try? data.write(to: file)
            let before = (documents.documents.count, NSApp.windows.filter(\.isVisible).count)
            let opened = await open(file)
            let after = (documents.documents.count, NSApp.windows.filter(\.isVisible).count)
            let said = opened.error ?? ""
            check(opened.document == nil && said.contains(file.lastPathComponent) && said.contains(reason) && before == after,
                  "\(what) doesn't open, and the alert says why: “\(said)”")
            opened.document?.close()
        }
    }

    // MARK: Saving and autosaving

    /// Saving finishes the text being typed (`onWillSave`); autosaving doesn't.
    private static func checkSaving(_ url: URL) async {
        let opened = await open(url)
        guard let document = opened.document, let window = document.windowControllers.first as? BadgeWindowController else {
            return check(false, "the saved badge didn't open: \(opened.error ?? "")")
        }
        final class Count { var value = 0 }
        let finished = Count()
        let finish = document.onWillSave
        document.onWillSave = {
            finished.value += 1
            finish?()
        }
        window.controller.perform("Add Guide") { $0.guides.append(Guide(axis: .horizontal, position: 12)) }
        // The edit's undo group closes, and the badge counts it as a change, once this pass of the run loop is over.
        await pause(0.2)
        check(document.hasUnautosavedChanges, "an edit leaves changes to autosave")
        let autosaveError: (any Error)? = await withCheckedContinuation { continuation in
            document.autosave(withImplicitCancellability: false) { continuation.resume(returning: $0) }
        }
        let autosaved = (try? Data(contentsOf: url)).flatMap { try? BadgeFile.read($0) }
        check(autosaveError == nil && autosaved?.design.guides.count == 2 && finished.value == 0,
              "autosaving writes the edit and leaves the text being typed alone (asked \(finished.value) times)")
        window.controller.perform("Add Guide") { $0.guides.append(Guide(axis: .horizontal, position: 24)) }
        await pause(0.2)
        let saveError = await save(document, to: url, .saveOperation)
        check(saveError == nil && finished.value == 1, "saving finishes the text being typed first (asked \(finished.value) times)")
        let saved = (try? Data(contentsOf: url)).flatMap { try? BadgeFile.read($0) }
        check(saved?.design == document.design && saved?.design.guides.count == 3, "the file has both edits")
        check(!document.isDocumentEdited, "…and the badge has no unsaved changes")
        document.close()
    }

    /// A badge with hundreds of photos is written while the person goes on working, and what they change meanwhile isn't lost.
    private static func checkLargeBadge(in folder: URL) async {
        var assets = AssetStore(), data = BadgeData(fields: [DataField(name: "Photo", kind: .picture)])
        for index in 0..<40 {
            // Like a photo's bytes, these can't be made smaller.
            var bytes = Data(count: 4_000_000)
            bytes.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
            var record = BadgeRecord()
            record.pictures[data.fields[0].id] = RecordPicture(asset: assets.add(bytes, fileExtension: "jpg"), pixelWidth: 3000, pixelHeight: 4000)
            data.records.append(record)
            if index == 0 { await pause(0.01) }
        }
        var design = BadgeDesign.blank()
        design.data = data
        let document = BadgeDocument(design: design, assets: assets), url = folder.appendingPathComponent("Large.dogtags")
        NSDocumentController.shared.addDocument(document)
        document.makeWindowControllers()
        document.showWindows()
        defer { document.close() }
        guard let window = document.windowControllers.first as? BadgeWindowController else { return check(false, "the large badge has a window") }
        await pause(0.5)
        document.updateChangeCount(.changeDone)
        endEvent()
        await pause(0.3)

        /// What happens on the main thread while the badge is saved.
        final class Pace {
            var last = ProcessInfo.processInfo.systemUptime, longest = 0.0
            var whileWriting: (() -> Void)?

            func tick() {
                let now = ProcessInfo.processInfo.systemUptime
                longest = max(longest, now - last)
                last = now
            }
        }
        func watched(_ begun: Int, _ pace: Pace, _ work: () async -> (any Error)?) async -> (error: (any Error)?, took: Double) {
            let started = pace.last
            let timer = Timer.scheduledTimer(withTimeInterval: 0.005, repeats: true) { _ in
                MainActor.assumeIsolated {
                    pace.tick()
                    guard document.savesBegun > begun else { return }
                    pace.whileWriting?()
                    pace.whileWriting = nil
                }
            }
            let error = await work()
            timer.invalidate()
            pace.tick()
            return (error, pace.last - started)
        }
        let calm = Pace()
        let kept = await watched(document.savesBegun, calm) {
            await withCheckedContinuation { continuation in document.autosave(withImplicitCancellability: false) { continuation.resume(returning: $0) } }
        }
        let draft = document.autosavedContentsFileURL.flatMap { try? Data(contentsOf: $0) }.flatMap { try? BadgeFile.read($0) }
        check(kept.error == nil && draft?.assets.files.count == 40, "an untitled badge with many photos is autosaved")
        check(calm.longest < max(0.1, kept.took / 3), String(format: "…without stopping the app (%.2f s, the longest pause %.3f s)", kept.took, calm.longest))

        let controller = window.controller!
        func drag(to position: Double) {
            controller.editContinuously("Move Guide", key: "check.guide") { $0.guides = [Guide(axis: .horizontal, position: position)] }
            endEvent()
        }
        controller.beginContinuousGesture()
        drag(to: 10)
        await pause(0.1)
        // AppKit looks at the file for a change as the next event comes, which it can't while the file is being written.
        endEvent()
        await pause(0.1)
        let busy = Pace()
        var hasDragged = false
        busy.whileWriting = {
            hasDragged = true
            drag(to: 20)
        }
        let error = await watched(document.savesBegun, busy) { await save(document, to: url, .saveAsOperation) }.error
        check(error == nil && hasDragged, "a drag can go on while the badge is saved")
        let written = (try? Data(contentsOf: url)).flatMap { try? BadgeFile.read($0) }
        check(written?.design.guides.map(\.position) == [10] && written?.assets.files.count == 40, "the file has the badge as it was when the save began")
        await pause(0.1)
        check(document.hasUnautosavedChanges && document.design.guides.map(\.position) == [20], "what was changed meanwhile still needs saving")
        controller.stopContinuousEdit()
        document.undoManager?.undo()
        await pause(0.1)
        check(document.design.guides.map(\.position) == [10] && !document.hasUnautosavedChanges, "and undoing it leads back to what was saved")
        document.undoManager?.redo()
        await pause(0.1)
        let again = await save(document, to: url, .autosaveInPlaceOperation)
        let last = (try? Data(contentsOf: url)).flatMap { try? BadgeFile.read($0) }
        check(again == nil && last?.design.guides.map(\.position) == [20] && !document.hasUnautosavedChanges, "the next autosave has it")
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Helpers

    /// Opens a file as File ▸ Open does.
    private static func open(_ url: URL) async -> (document: BadgeDocument?, wasOpen: Bool, error: String?) {
        await withCheckedContinuation { continuation in
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, wasOpen, error in
                // What the alert says when the error is presented.
                let alert = error.map { error in
                    let alert = NSAlert(error: error)
                    return [alert.messageText, alert.informativeText].filter { !$0.isEmpty }.joined(separator: " / ")
                }
                continuation.resume(returning: (document as? BadgeDocument, wasOpen, alert))
            }
        }
    }

    private static func save(_ document: NSDocument, to url: URL, _ operation: NSDocument.SaveOperationType) async -> (any Error)? {
        await withCheckedContinuation { continuation in
            document.save(to: url, ofType: BadgeFile.typeIdentifier, for: operation) { continuation.resume(returning: $0) }
        }
    }

    /// Undo steps, which count as changes, end with the event they were made in. Timers aren't events.
    private static func endEvent() {
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                          subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// The headline of each alert on the window: the sheet attached to it, and any waiting behind that one.
    private static func warnings(on window: NSWindow) -> [String] {
        window.sheets.compactMap { sheet in
            texts(in: sheet.contentView).first { $0.hasSuffix("couldn’t be read.") }
        }
    }

    private static func texts(in view: NSView?) -> [String] {
        guard let view else { return [] }
        let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
        return own + view.subviews.flatMap { texts(in: $0) }
    }

    private static func dismissSheets(on window: NSWindow) {
        for sheet in window.sheets { window.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
    }

    /// A small PNG.
    private static func picture(red: CGFloat) -> Data {
        guard let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Data() }
        context.setFillColor(CGColor(srgbRed: red, green: 0.4, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : Data()
    }

    private static func pictureLayer(_ name: String, _ asset: AssetID, x: Double) -> Layer {
        Layer(name: name, content: .image(ImageContent(asset: asset, pixelWidth: 8, pixelHeight: 8)),
              placement: Placement(x: x, y: 10, width: 20, height: 20))
    }
}
#endif
