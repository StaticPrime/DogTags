import AppKit
import DogTagsKit
import SwiftUI

/// The tables and views there are, thousands if need be. The arrow keys, type select and VoiceOver work as in any list.
struct DatabaseTableList: NSViewRepresentable {
    let items: [DatabaseSheetModel.Item]
    let selected: DatabaseSheetModel.Item?
    let select: (DatabaseSheetModel.Item?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.addTableColumn(NSTableColumn(identifier: .init("Name")))
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 22
        table.backgroundColor = .clear
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.setAccessibilityLabel("Tables and Views")
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let list = context.coordinator
        list.select = select
        list.isUpdating = true
        defer { list.isUpdating = false }
        table.isEnabled = context.environment.isEnabled
        if list.items != items {
            list.items = items
            table.reloadData()
        }
        let row = selected.flatMap { selected in items.firstIndex { $0.id == selected.id } } ?? -1
        guard table.selectedRow != row else { return }
        if row >= 0 {
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        } else {
            table.deselectAll(nil)
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var items: [DatabaseSheetModel.Item] = []
        var select: (DatabaseSheetModel.Item?) -> Void = { _ in }
        /// Whether the selection is being set, rather than chosen by the person.
        var isUpdating = false

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier("Table"), item = items[row]
            let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? Self.makeCell(id)
            cell.imageView?.image = NSImage(systemSymbolName: item.table.isView ? "eye" : "tablecells", accessibilityDescription: nil)
            // Words with a look of their own don't take the field's way to end a line that's too long.
            let line = NSMutableParagraphStyle()
            line.lineBreakMode = .byTruncatingTail
            let words = NSMutableAttributedString(string: item.name)
            if !item.schema.isEmpty { words.append(NSAttributedString(string: "  \(item.schema)", attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)])) }
            words.addAttribute(.paragraphStyle, value: line, range: NSRange(location: 0, length: words.length))
            cell.textField?.attributedStringValue = words
            cell.toolTip = item.schema.isEmpty ? item.name : "\(item.name), in \(item.schema)"
            cell.textField?.setAccessibilityLabel("\(item.name), \(item.table.isView ? "view" : "table")\(item.schema.isEmpty ? "" : ", in \(item.schema)")")
            return cell
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? { items[row].name }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let table = notification.object as? NSTableView else { return }
            select(items.indices.contains(table.selectedRow) ? items[table.selectedRow] : nil)
        }

        private static func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView(), image = NSImageView(), text = NSTextField(labelWithString: "")
            cell.identifier = id
            text.lineBreakMode = .byTruncatingTail
            text.maximumNumberOfLines = 1
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            image.contentTintColor = .secondaryLabelColor
            image.setAccessibilityElement(false)
            for view in [image, text] {
                view.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(view)
            }
            cell.imageView = image
            cell.textField = text
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4), image.widthAnchor.constraint(equalToConstant: 18), image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 5), text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
    }
}

/// The first rows of what's chosen, under their columns' names. Only to look at.
struct RowsPreview: NSViewRepresentable {
    let preview: DatabasePreview

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.style = .plain
        // The room between the rows goes half above each, so that the words stand in the middle.
        table.rowHeight = 15
        table.intercellSpacing.height = 5
        table.backgroundColor = .clear
        table.gridStyleMask = .solidVerticalGridLineMask
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.allowsColumnReordering = false
        table.selectionHighlightStyle = .none
        table.setAccessibilityLabel("First Rows")
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let columns = preview.columns, rows = preview.rows
        guard context.coordinator.columns != columns || context.coordinator.rows != rows else { return }
        (context.coordinator.columns, context.coordinator.rows) = (columns, rows)
        table.tableColumns.forEach(table.removeTableColumn)
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        for (index, name) in columns.enumerated() {
            let column = NSTableColumn(identifier: .init("\(index)"))
            column.title = name
            // As wide as its first values, within reason.
            let widest = ([name] + rows.prefix(8).compactMap { $0.indices.contains(index) ? $0[index] : nil }).map { $0.prefix(40).size(withAttributes: [.font: font]).width }.max() ?? 0
            column.minWidth = 40
            column.width = min(max(widest + 16, 50), 200)
            table.addTableColumn(column)
        }
        table.reloadData()
        // To the very top and left, where the first row is under the headings and not behind them. (Once the headings have their height, too.)
        func scrollToStart() {
            let clip = scroll.contentView
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
        }
        scrollToStart()
        Task { scrollToStart() }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var columns: [String] = []
        var rows: [[String]] = []

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let place = column.flatMap({ Int($0.identifier.rawValue) }) else { return nil }
            let id = NSUserInterfaceItemIdentifier("Value")
            let text = tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField ?? {
                let text = NSTextField(labelWithString: "")
                text.identifier = id
                text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                text.lineBreakMode = .byTruncatingTail
                return text
            }()
            text.stringValue = rows[row].indices.contains(place) ? rows[row][place] : ""
            text.toolTip = text.stringValue
            return text
        }
    }
}

extension NSView {
    /// Gives the keyboard to a control that has just taken another's place in a sheet: it may not be in the window yet, and the one that goes away
    /// leaves the keyboard to the window as it goes. Anything the person puts it in meanwhile keeps it.
    func takeKeyboardOnceShown() {
        Task { [weak self] in
            var hasTaken = false
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(40))
                guard let self else { return }
                guard let window = self.window else { continue }
                if hasTaken, window.firstResponder !== window { continue }
                hasTaken = window.makeFirstResponder(self) || hasTaken
            }
        }
    }
}

private extension Substring {
    func size(withAttributes attributes: [NSAttributedString.Key: Any]) -> CGSize { (String(self) as NSString).size(withAttributes: attributes) }
}

/// Where a query is typed: plain letters of one width, with nothing changed, corrected or finished for the person. Tab goes on to the next
/// control, and Option-Tab types one.
struct QueryEditor: NSViewRepresentable {
    @Binding var text: String
    /// Takes the keyboard whenever this changes to something else than 0.
    var turn = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollablePlainDocumentContentTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.isRichText = false
        view.importsGraphics = false
        view.usesFontPanel = false
        view.usesFindBar = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.inlinePredictionType = .no
        if #available(macOS 15.0, *) { view.writingToolsBehavior = .none }
        view.textContainerInset = NSSize(width: 4, height: 5)
        view.drawsBackground = false
        scroll.drawsBackground = false
        view.setAccessibilityLabel("Query")
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        context.coordinator.text = $text
        view.isEditable = context.environment.isEnabled
        if view.string != text { view.string = text }
        guard context.coordinator.turn != turn else { return }
        context.coordinator.turn = turn
        if turn != 0 { view.takeKeyboardOnceShown() }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>?
        var turn = 0

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text?.wrappedValue = view.string
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertTab(_:)): view.window?.selectNextKeyView(nil)
            case #selector(NSResponder.insertBacktab(_:)): view.window?.selectPreviousKeyView(nil)
            default: return false
            }
            return true
        }
    }
}
