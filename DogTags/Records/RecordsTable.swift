import AppKit
import DogTagsKit
import SwiftUI

/// The list of records: an AppKit table, so thousands of rows scroll smoothly, with everything a list does from the keyboard.
struct RecordsTable: NSViewRepresentable {
    let model: RecordsListModel
    let rows: [RecordRow]
    let selected: Set<RecordID>

    func makeCoordinator() -> RecordsTableController { RecordsTableController(model: model) }

    func makeNSView(context: Context) -> NSScrollView { context.coordinator.scrollView }

    func updateNSView(_ view: NSScrollView, context: Context) { context.coordinator.show(rows, selected: selected) }
}

/// Runs the records table: its rows, the selection, dragging rows to reorder them, and what's dropped on it.
final class RecordsTableController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let scrollView = NSScrollView()
    let table = RecordsTableView()
    private let model: RecordsListModel
    private(set) var rows: [RecordRow] = []
    /// Set while the table is made to show what's selected, so it isn't taken for a click.
    private var isShowing = false

    static let rowType = NSPasteboard.PasteboardType("com.pugglesoft.dogtags.record")

    private var controller: DesignController? { model.controller }
    private var window: BadgeWindowController? { model.controller?.badgeWindow }

    init(model: RecordsListModel) {
        self.model = model
        super.init()
        let column = NSTableColumn(identifier: .init("Record"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .sourceList
        table.rowHeight = 32
        table.backgroundColor = .clear
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Records")
        table.registerForDraggedTypes([Self.rowType] + RecordsDrop.types)
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.commands = self
        scrollView.documentView = table
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
    }

    // MARK: Showing

    func show(_ rows: [RecordRow], selected: Set<RecordID>) {
        isShowing = true
        defer { isShowing = false }
        if rows != self.rows {
            let old = self.rows
            self.rows = rows
            if rows.count == old.count, !zip(rows, old).contains(where: { $0.id != $1.id }) {
                table.reloadData(forRowIndexes: IndexSet(rows.indices.filter { rows[$0] != old[$0] }), columnIndexes: [0])
            } else {
                table.reloadData()
            }
        }
        let wanted = selected.isEmpty ? IndexSet() : IndexSet(rows.indices.filter { selected.contains(rows[$0].id) })
        guard table.selectedRowIndexes != wanted else { return }
        table.selectRowIndexes(wanted, byExtendingSelection: false)
        // Selected from elsewhere: a record just added, or the one the card has gone on to.
        guard let first = wanted.first, table.visibleRect.height > 0 else { return }
        let visible = table.rows(in: table.visibleRect)
        if !wanted.contains(where: { NSLocationInRange($0, visible) }) { table.scrollRowToVisible(first) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("RecordCell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? RecordCellView ?? RecordCellView()
        cell.identifier = id
        cell.show(rows[row], assets: controller?.assets)
        return cell
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        rows.indices.contains(row) ? rows[row].title : nil
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isShowing else { return }
        model.select(ids(at: table.selectedRowIndexes))
    }

    private func ids(at indexes: IndexSet) -> Set<RecordID> { Set(indexes.filter(rows.indices.contains).map { rows[$0].id }) }

    // MARK: Commands on rows

    /// The records selected in the list: only ones that can be seen.
    var selected: Set<RecordID> { ids(at: table.selectedRowIndexes) }

    func deleteSelected() {
        guard !selected.isEmpty else { return NSSound.beep() }
        window?.recordsDelete(selected)
    }

    func duplicateSelected() {
        guard !selected.isEmpty else { return NSSound.beep() }
        window?.recordsDuplicate(selected)
    }

    /// The menu for the rows clicked: the one row, or the selection when the row is part of it.
    func menu(forRow row: Int) -> NSMenu? {
        guard rows.indices.contains(row) else { return nil }
        let clicked = rows[row].id, ids = selected.contains(clicked) ? selected : [clicked]
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, isEnabled: Bool = true, _ action: @escaping () -> Void) {
            let item = RecordMenuAction.item(title: title, run: action)
            item.isEnabled = isEnabled
            menu.addItem(item)
        }
        add("Show on Card", isEnabled: ids.count == 1 && controller?.state.shownRecordID != clicked) { [weak self] in self?.controller?.showRecord(clicked) }
        add("Duplicate") { [weak self] in self?.window?.recordsDuplicate(ids) }
        menu.addItem(.separator())
        let isPrinted = rows.contains { $0.printed != nil && ids.contains($0.id) }
        add("Mark as Not Printed", isEnabled: isPrinted) { [weak self] in self?.controller?.document?.editHistory { $0.markUnprinted(ids) } }
        menu.addItem(.separator())
        add("Delete") { [weak self] in self?.window?.recordsDelete(ids) }
        return menu
    }

    // MARK: Dragging rows

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        // A search shows only some of the list, which says nothing about where a row would go in all of it.
        guard !model.isSearching, rows.indices.contains(row) else { return nil }
        let item = NSPasteboardItem()
        item.setString(rows[row].id.uuidString, forType: Self.rowType)
        return item
    }

    private func draggedRows(_ info: NSDraggingInfo) -> Set<RecordID> {
        guard info.draggingSource as? NSTableView === table, !model.isSearching else { return [] }
        return Set(info.draggingPasteboard.pasteboardItems?.compactMap { $0.string(forType: Self.rowType).flatMap(RecordID.init(uuidString:)) } ?? [])
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        if info.draggingSource as? NSTableView === table {
            guard !draggedRows(info).isEmpty else { return [] }
            if operation == .on { tableView.setDropRow(row, dropOperation: .above) }
            return .move
        }
        guard window?.window?.attachedSheet == nil, let contents = RecordsDrop.contents(of: info) else { return [] }
        if RecordsDrop.isOnePicture(contents), let person = self.row(under: info) {
            tableView.setDropRow(person, dropOperation: .on)
            return .copy
        }
        // A picture that isn't a file has no name to find its person by.
        guard contents != .loosePicture else { return [] }
        tableView.setDropRow(-1, dropOperation: .on)
        return .copy
    }

    /// The row the pointer is over in a drag.
    private func row(under info: NSDraggingInfo) -> Int? {
        let row = table.row(at: table.convert(info.draggingLocation, from: nil))
        return rows.indices.contains(row) ? row : nil
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        let dragged = draggedRows(info)
        if !dragged.isEmpty {
            controller?.editData(dragged.count == 1 ? "Move Record" : "Move Records") { $0.moveRecords(dragged, to: row) }
            return true
        }
        guard let window, let contents = RecordsDrop.contents(of: info) else { return false }
        if dropOperation == .on, rows.indices.contains(row), RecordsDrop.isOnePicture(contents) {
            return window.recordsTakeDroppedPicture(from: info.draggingPasteboard, for: rows[row].id)
        }
        switch contents {
        case let .table(file): window.recordsImport(from: file)
        case let .pictures(files): window.recordsMatchPhotos(in: files)
        case .loosePicture: return false
        }
        return true
    }
}

/// What a menu item made here does. The item holds on to it.
final class RecordMenuAction: NSObject {
    private let run: () -> Void

    private init(_ run: @escaping () -> Void) { self.run = run }

    /// A menu item that runs a closure.
    static func item(title: String, run: @escaping () -> Void) -> NSMenuItem {
        let action = RecordMenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }

    @objc private func choose(_ sender: Any?) { run() }
}

/// The records table itself: Delete, Duplicate and the rows' menu go to its controller.
final class RecordsTableView: NSTableView {
    weak var commands: RecordsTableController?

    override func keyDown(with event: NSEvent) {
        let keys = event.modifierFlags.intersection([.command, .option, .control])
        // Backspace and forward delete.
        if keys.isEmpty, event.keyCode == 51 || event.keyCode == 117 { commands?.deleteSelected() } else { super.keyDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // Lets the table outline the row clicked.
        _ = super.menu(for: event)
        return commands?.menu(forRow: row(at: convert(event.locationInWindow, from: nil)))
    }

    /// Edit ▸ Delete and Duplicate, while the list has the keyboard.
    @objc func delete(_ sender: Any?) { commands?.deleteSelected() }
    @objc func dtDuplicate(_ sender: Any?) { commands?.duplicateSelected() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(delete(_:)), #selector(dtDuplicate(_:)): selectedRow >= 0
        default: super.validateUserInterfaceItem(item)
        }
    }
}

/// A row: the person's photo, what they're called, and a small printer once their badge has been printed.
final class RecordCellView: NSTableCellView {
    private let picture = NSImageView(), title = NSTextField(labelWithString: ""), mark = NSImageView()
    private var loading: Task<Void, Never>?
    private var key: RecordPictureKey?

    private static let person = NSImage(systemSymbolName: "person.crop.square", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 18, weight: .light))
    private static let printer = NSImage(systemSymbolName: "printer.fill", accessibilityDescription: "Printed")?
        .withSymbolConfiguration(.init(pointSize: 9, weight: .regular))

    init() {
        super.init(frame: .zero)
        picture.wantsLayer = true
        picture.layer?.cornerRadius = 4
        picture.layer?.cornerCurve = .continuous
        picture.layer?.masksToBounds = true
        picture.imageScaling = .scaleProportionallyDown
        picture.setAccessibilityElement(false)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        mark.image = Self.printer
        mark.setContentHuggingPriority(.required, for: .horizontal)
        textField = title
        imageView = picture
        let row = NSStackView(views: [picture, title, mark])
        row.spacing = 7
        row.distribution = .fill
        title.setContentHuggingPriority(.init(1), for: .horizontal)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            picture.widthAnchor.constraint(equalToConstant: 24),
            picture.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { colorSymbols() }
    }

    private func colorSymbols() {
        let isOnColor = backgroundStyle == .emphasized
        mark.contentTintColor = isOnColor ? .alternateSelectedControlTextColor.withAlphaComponent(0.8) : .tertiaryLabelColor
        picture.contentTintColor = isOnColor ? .alternateSelectedControlTextColor.withAlphaComponent(0.8) : .secondaryLabelColor
    }

    func show(_ row: RecordRow, assets: AssetStore?) {
        title.stringValue = row.title
        title.toolTip = row.title
        mark.isHidden = row.printed == nil
        mark.toolTip = row.printed.map { "Printed \($0.formatted(date: .abbreviated, time: .shortened))" }
        colorSymbols()
        guard row.picture != key || picture.image == nil else { return }
        loading?.cancel()
        key = row.picture
        guard let key = row.picture, let data = assets?[key.asset] else { return showPerson() }
        if let image = RecordPictures.cached(key) { return showPhoto(image) }
        showPerson()
        loading = Task { [weak self] in
            guard let image = await RecordPictures.picture(key, from: data), !Task.isCancelled, let self, self.key == key else { return }
            self.showPhoto(image)
        }
    }

    private func showPerson() {
        picture.layer?.contents = nil
        picture.image = Self.person
    }

    /// The photo fills its square, cut at the edges.
    private func showPhoto(_ photo: CGImage) {
        let side = min(photo.width, photo.height)
        // Photos are cropped with the face near the top, so what's cut from a tall one is mostly under it.
        let part = CGRect(x: (photo.width - side) / 2, y: (photo.height - side) / 4, width: side, height: side)
        picture.image = NSImage(cgImage: photo.cropping(to: part) ?? photo, size: NSSize(width: 24, height: 24))
    }

    /// Whether a photo is showing, for checks.
    var showsPhoto: Bool { picture.image != nil && picture.image !== Self.person }
    var showsPrinted: Bool { !mark.isHidden }
}
