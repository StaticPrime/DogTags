import AppKit
import DogTagsKit
import UniformTypeIdentifiers

extension CardCanvasView {
    /// Called once, as the canvas is made, to take dropped files and pictures.
    func setUpDropping() {
        registerForDraggedTypes(CanvasDrop.types)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let count = CanvasDrop.pictureCount(sender)
        guard count > 0 else {
            showDropTarget(nil)
            return []
        }
        let point = cardPoint(fromView: convert(sender.draggingLocation, from: nil))
        // Option over a picture: the picture dropped takes its place.
        if NSEvent.modifierFlags.contains(.option), let layer = dropImageLayer(at: point) {
            showDropTarget(.replacing(layer.id))
            sender.numberOfValidItemsForDrop = 1
        } else {
            showDropTarget(.card)
            sender.numberOfValidItemsForDrop = count
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { showDropTarget(nil) }

    override func draggingEnded(_ sender: NSDraggingInfo) { showDropTarget(nil) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let target = chrome.dropTarget ?? .card
        showDropTarget(nil)
        guard CanvasDrop.pictureCount(sender) > 0 else { return false }
        endTextEditing(commit: true, closingStep: true)
        let point = cardPoint(fromView: convert(sender.draggingLocation, from: nil))
        CanvasDrop.receive(sender.draggingPasteboard) { [weak self] pictures in
            self?.placeDroppedPictures(pictures, at: point, target: target)
        }
        return true
    }

    private func showDropTarget(_ target: CanvasDropTarget?) {
        guard chrome.dropTarget != target else { return }
        chrome.dropTarget = target
        needsDisplay = true
    }

    /// The topmost image layer at a point on the card that can take a new picture: shown, to the person on the card too, and
    /// not locked.
    func dropImageLayer(at point: CGPoint) -> Layer? {
        let hidden = Set(controller.sideAsShown.allLayers.lazy.filter(\.isHidden).map(\.id))
        func find(in layers: [Layer]) -> Layer? {
            for layer in layers.reversed() where !hidden.contains(layer.id) && !layer.isLocked {
                if let group = layer.group {
                    if let found = find(in: group.layers) { return found }
                } else if layer.image != nil, layer.placement.contains(point) {
                    return layer
                }
            }
            return nil
        }
        return find(in: controller.side.layers)
    }

    /// New image layers for pictures dropped at a point on the card, each a little below and right of the one before;
    /// or with Option held over a picture, the first one in its place, keeping its frame.
    private func placeDroppedPictures(_ pictures: [DroppedPicture], at point: CGPoint, target: CanvasDropTarget) {
        guard !pictures.isEmpty else { return }
        if case let .replacing(id) = target {
            guard let picture = pictures.first, let current = controller.side.layer(id: id)?.image,
                  let made = ImageImport.makeLayer(from: picture.data, fileExtension: picture.fileExtension, name: picture.name,
                                                   in: controller)?.image else { return NSSound.beep() }
            var image = current
            image.asset = made.asset
            image.pixelWidth = made.pixelWidth
            image.pixelHeight = made.pixelHeight
            image.originalName = made.originalName
            image.crop = .unit
            if image != current { controller.editLayers([id], "Replace Image") { $0.image = image } }
            controller.select([id])
        } else {
            // Pictures dropped beside the card still land on it.
            let card = design.bounds
            let center = CGPoint(x: min(max(point.x, card.minX), card.maxX), y: min(max(point.y, card.minY), card.maxY))
            let step = 3.0
            let layers = pictures.enumerated().compactMap { index, picture in
                ImageImport.makeLayer(from: picture.data, fileExtension: picture.fileExtension, name: picture.name, in: controller,
                                      center: CGPoint(x: center.x + Double(index) * step, y: center.y + Double(index) * step))
            }
            guard !layers.isEmpty else { return NSSound.beep() }
            controller.insert(layers, actionName: layers.count == 1 ? "Add Image" : "Add Images")
        }
        window?.makeFirstResponder(self)
    }
}

/// A picture dropped on the canvas: its bytes, the extension they're kept under, and a name for its layer.
struct DroppedPicture {
    var data: Data
    var fileExtension: String
    var name: String
}

/// Pictures dragged onto the canvas from other apps: files (from the Finder), files an app promises to write out once
/// they're dropped (Photos does, as do web pages), and picture data (PNG or TIFF).
enum CanvasDrop {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff]
        + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    private enum Dragged {
        case file(URL)
        case promise(NSFilePromiseReceiver)
    }

    /// What's dragged, one thing per dragged item: its file, or the promise of one.
    private static func dragged(_ pasteboard: NSPasteboard) -> [Dragged] {
        let objects = pasteboard.readObjects(forClasses: [NSURL.self, NSFilePromiseReceiver.self],
                                             options: [.urlReadingFileURLsOnly: true]) ?? []
        return objects.compactMap { object in
            if let url = object as? URL { return .file(url) }
            if let receiver = object as? NSFilePromiseReceiver { return .promise(receiver) }
            return nil
        }
    }

    private static func isPicture(_ type: UTType) -> Bool {
        ImageImport.readableTypes.contains { type.conforms(to: $0) }
    }

    private static func isPicture(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension).map(isPicture) ?? false
    }

    private static func promisesPicture(_ receiver: NSFilePromiseReceiver) -> Bool {
        receiver.fileTypes.contains { UTType($0).map(isPicture) ?? false }
    }

    /// The picture data dragged, when no files are: PNG, or TIFF kept as PNG.
    private static func pictureData(_ pasteboard: NSPasteboard) -> Data? {
        if let png = pasteboard.data(forType: .png) { return png }
        guard let tiff = pasteboard.data(forType: .tiff) else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    }

    /// How many pictures are dragged.
    static func pictureCount(_ pasteboard: NSPasteboard) -> Int {
        let things = dragged(pasteboard)
        guard things.isEmpty else {
            return things.filter { thing in
                switch thing {
                case let .file(url): isPicture(url)
                case let .promise(receiver): promisesPicture(receiver)
                }
            }.count
        }
        return pasteboard.availableType(from: [.png, .tiff]) != nil ? 1 : 0
    }

    /// The count for a drag, worked out once however often the drag moves.
    private static var counted: (drag: Int, count: Int)?

    static func pictureCount(_ info: NSDraggingInfo) -> Int {
        if let counted, counted.drag == info.draggingSequenceNumber { return counted.count }
        let count = pictureCount(info.draggingPasteboard)
        counted = (info.draggingSequenceNumber, count)
        return count
    }

    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// The pictures dropped: files as they are, promised files once their app has written them out (into a folder
    /// of their own, cleared once they're read), or the picture data. Call it while the drop happens, before the
    /// promises go away. Files that turn out not to be pictures are left out.
    static func receive(_ pasteboard: NSPasteboard, completion: @escaping @MainActor ([DroppedPicture]) -> Void) {
        var urls: [URL] = []
        var promises: [NSFilePromiseReceiver] = []
        let things = dragged(pasteboard)
        for thing in things {
            switch thing {
            case let .file(url): if isPicture(url) { urls.append(url) }
            case let .promise(receiver): if promisesPicture(receiver) { promises.append(receiver) }
            }
        }
        if things.isEmpty, let data = pictureData(pasteboard) {
            completion([DroppedPicture(data: data, fileExtension: "png", name: "Image")])
            return
        }
        guard !promises.isEmpty else {
            completion(read(urls))
            return
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Dropped Pictures", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let received = DropLock<[URL]>([])
        let group = DispatchGroup()
        for receiver in promises {
            // One answer for each file it promises.
            let waiting = DropLock(max(receiver.fileTypes.count, 1))
            for _ in 0..<waiting.value { group.enter() }
            receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: promiseQueue) { url, error in
                if error == nil { received.update { $0.append(url) } }
                let left = waiting.update { count -> Int in
                    count -= 1
                    return count
                }
                if left >= 0 { group.leave() }
            }
        }
        // An app that never writes its files out doesn't hold up the rest for long.
        let finished = DropLock(false)
        let files = urls
        let finish: @Sendable () -> Void = {
            let first = finished.update { done -> Bool in
                defer { done = true }
                return !done
            }
            guard first else { return }
            let promised = received.value
            Task { @MainActor in
                completion(read(files + promised))
                try? FileManager.default.removeItem(at: folder)
            }
        }
        group.notify(queue: .main, execute: finish)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: finish)
    }

    /// The pictures in these files, in order, leaving out any that aren't.
    private static func read(_ urls: [URL]) -> [DroppedPicture] {
        urls.compactMap { url in
            guard let picture = ImageImport.read(url) else { return nil }
            return DroppedPicture(data: picture.data, fileExtension: picture.fileExtension, name: url.deletingPathExtension().lastPathComponent)
        }
    }
}

/// A value set on one thread and read on another.
private nonisolated final class DropLock<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value { lock.withLock { stored } }

    /// Changes the value in place, with nothing else changing it meanwhile.
    func update<Result>(_ change: (inout Value) -> Result) -> Result { lock.withLock { change(&stored) } }
}
