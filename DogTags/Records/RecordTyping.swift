import AppKit
import DogTagsKit

/// Values being typed in the record inspector.
///
/// What's typed goes into the badge with each key, so the card shows it at once and there's nothing to lose by clicking elsewhere,
/// saving or printing. All the typing in a field, however long it takes, is one undo step, unless the badge is saved in the middle
/// of it. Typing for a great many records at once waits for a short pause first, and is put in before any command runs and before
/// a click does anything.
final class RecordTyping {
    private weak var controller: DesignController?
    /// The field and records being typed in, whose undo step is still going on.
    private var current: (field: FieldID, records: Set<RecordID>)?
    /// The field being typed in.
    var field: FieldID? { current?.field }
    /// Whether anything has gone in for `current`.
    private var hasBegun = false
    private var waiting: (() -> Void)?
    private var timer: Timer?
    private let observers = Observers()

    /// How many records are changed with every key.
    static let mostAtOnce = 100
    private static let pause = 0.3

    init(controller: DesignController) {
        self.controller = controller
    }

    /// Starts watching for commands and for Undo, once there's any typing.
    private func watch() {
        guard observers.tokens.isEmpty else { return }
        let center = NotificationCenter.default
        // Save, Print and the rest, from the menu or their keys.
        observers.tokens.append(center.addObserver(forName: NSMenu.willSendActionNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        })
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            observers.tokens.append(center.addObserver(forName: name, object: controller?.undoManager, queue: nil) { [weak self] _ in
                // What's typed next is a step of its own.
                MainActor.assumeIsolated { self?.current = nil }
            })
        }
    }

    /// Stops watching when the inspector goes.
    private nonisolated final class Observers {
        var tokens: [any NSObjectProtocol] = []
        /// Watches for clicks, while something is waiting.
        var clicks: Any?

        func ignoreClicks() {
            if let clicks { NSEvent.removeMonitor(clicks) }
            clicks = nil
        }

        deinit {
            tokens.forEach(NotificationCenter.default.removeObserver)
            ignoreClicks()
        }
    }

    /// Takes in what a field says now.
    func type(_ value: String, in field: DataField, of records: Set<RecordID>) {
        guard let controller, !records.isEmpty else { return }
        watch()
        if current?.field != field.id || current?.records != records {
            finish()
            // One step until the typing ends, however long the pauses in it.
            controller.beginContinuousGesture()
            current = (field.id, records)
            hasBegun = false
        }
        waiting = { [weak self] in self?.apply(value, to: field, of: records) }
        guard records.count > Self.mostAtOnce else { return flush() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.pause, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
        // A click on the window's close button, or on Print in the toolbar, is no menu command.
        guard observers.clicks == nil else { return }
        observers.clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.flush() }
            return event
        }
    }

    /// Puts in what's waiting for a pause in the typing.
    func flush() {
        timer?.invalidate()
        timer = nil
        observers.ignoreClicks()
        let waiting = waiting
        self.waiting = nil
        waiting?()
    }

    /// The typing in a field is over: the next is a new undo step.
    func finish() {
        flush()
        guard current != nil else { return }
        current = nil
        controller?.stopContinuousEdit()
    }

    private func apply(_ value: String, to field: DataField, of records: Set<RecordID>) {
        guard let controller, controller.data.field(id: field.id) != nil else { return }
        // When macOS has saved in the middle of the typing, what's typed from there is a step of its own. A step is what tells
        // the badge there's more to save, both as it's made and as it's undone.
        if hasBegun, controller.document?.hasUnautosavedChanges == false {
            controller.stopContinuousEdit()
            controller.beginContinuousGesture()
        }
        controller.editContinuously("Change \(field.name)", key: "record.\(field.id)", update: [.data, .content]) { design in
            if records.count == 1, let record = records.first {
                if let index = design.data.index(ofRecord: record) { design.data.records[index][field.id] = value }
            } else {
                for index in design.data.records.indices where records.contains(design.data.records[index].id) { design.data.records[index][field.id] = value }
            }
        }
        hasBegun = true
    }
}

/// Asks the inspector to put the keyboard in a record's first field: for one that's just been added.
@Observable
final class RecordFocusRequest {
    static let shared = RecordFocusRequest()
    private(set) var record: RecordID?

    func ask(for record: RecordID) { self.record = record }

    /// Takes the request, if it's for this record.
    func take(for record: RecordID?) -> Bool {
        guard let wanted = self.record, wanted == record else { return false }
        self.record = nil
        return true
    }
}
