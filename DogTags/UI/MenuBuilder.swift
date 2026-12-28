import AppKit
import DogTagsKit

/// Actions reached through the responder chain. They're declared here so the menu bar can name them; each part of
/// the window implements its own, mostly on `BadgeWindowController` (see the extensions beside it).
@objc protocol BadgeCommands {
    // File
    func dtNewFromTemplate(_ sender: Any?)
    func dtExportPDF(_ sender: Any?)
    func dtExportPNG(_ sender: Any?)
    func dtPrintSheets(_ sender: Any?)
    /// Prints with DogTags' own drivers.
    func dtPrintDirectly(_ sender: Any?)
    func dtShowPrintHistory(_ sender: Any?)
    /// The app delegate's: it works with no badge open.
    func showPrinterDoctor(_ sender: Any?)
    /// The app delegate's too: checking a badge, and the keys codes are signed with.
    func showVerifyBadge(_ sender: Any?)
    func showSigningKeys(_ sender: Any?)
    // Edit
    func dtDeselectAll(_ sender: Any?)
    func dtDuplicate(_ sender: Any?)
    // Insert
    func dtInsertText(_ sender: Any?)
    func dtInsertImage(_ sender: Any?)
    /// The menu item's `representedObject` is a `ShapeKind` raw value.
    func dtInsertShape(_ sender: Any?)
    func dtInsertGradient(_ sender: Any?)
    /// The item's `representedObject` is a `Symbology` raw value.
    func dtInsertBarcode(_ sender: Any?)
    func dtInsertContactCard(_ sender: Any?)
    /// The item's `representedObject` is a `PlaceholderKind` raw value.
    func dtInsertPlaceholder(_ sender: Any?)
    /// The item's `representedObject` is a field's id, as a string.
    func dtInsertField(_ sender: Any?)
    /// The item's `representedObject` is a `PatternKind` raw value.
    func dtInsertPattern(_ sender: Any?)
    func dtInsertMicrotext(_ sender: Any?)
    /// A second, faint copy of each person's photo.
    func dtInsertGhostImage(_ sender: Any?)
    /// A shape with a hologram's look.
    func dtInsertHologram(_ sender: Any?)
    /// A QR code signed with one of this Mac's keys.
    func dtInsertSignedCode(_ sender: Any?)
    // Arrange
    func dtBringToFront(_ sender: Any?)
    func dtBringForward(_ sender: Any?)
    func dtSendBackward(_ sender: Any?)
    func dtSendToBack(_ sender: Any?)
    /// The item's tag is an `AlignEdge` raw value.
    func dtAlign(_ sender: Any?)
    /// The item's tag is 0 for across, 1 for down.
    func dtDistribute(_ sender: Any?)
    func dtFlipHorizontally(_ sender: Any?)
    func dtFlipVertically(_ sender: Any?)
    func dtRotateLeft(_ sender: Any?)
    func dtRotateRight(_ sender: Any?)
    func dtGroup(_ sender: Any?)
    func dtUngroup(_ sender: Any?)
    func dtLock(_ sender: Any?)
    func dtUnlockAll(_ sender: Any?)
    func dtHide(_ sender: Any?)
    func dtShowAllLayers(_ sender: Any?)
    // Card
    func dtShowFront(_ sender: Any?)
    func dtShowBack(_ sender: Any?)
    func dtToggleBackSide(_ sender: Any?)
    /// The item's `representedObject` is a `CardStock` id.
    func dtSetCardStock(_ sender: Any?)
    func dtCustomCardSize(_ sender: Any?)
    /// The item's `representedObject` is an `Orientation` raw value.
    func dtSetOrientation(_ sender: Any?)
    /// The item's `representedObject` is a `ZoneKind` raw value.
    func dtToggleZone(_ sender: Any?)
    func dtEditStripe(_ sender: Any?)
    /// What's read from the card's chip and written to it.
    func dtEditChip(_ sender: Any?)
    /// What's on the pass people keep in Apple Wallet.
    func dtEditPass(_ sender: Any?)
    /// Saves people's passes as files.
    func dtExportPasses(_ sender: Any?)
    /// Reads and writes people's cards on a card reader.
    func dtEncodeChips(_ sender: Any?)
    // Data
    func dtEditFields(_ sender: Any?)
    func dtAddRecord(_ sender: Any?)
    func dtDuplicateRecords(_ sender: Any?)
    func dtDeleteRecords(_ sender: Any?)
    func dtShowNextRecord(_ sender: Any?)
    func dtShowPreviousRecord(_ sender: Any?)
    /// Shows the design itself on the card instead of a record.
    func dtShowDesign(_ sender: Any?)
    func dtImportRecords(_ sender: Any?)
    func dtExportRecords(_ sender: Any?)
    func dtLinkFile(_ sender: Any?)
    /// Brings records in from a database, once or to refresh from.
    func dtLinkDatabase(_ sender: Any?)
    func dtRefreshLinkedFile(_ sender: Any?)
    func dtUnlinkFile(_ sender: Any?)
    func dtMatchPhotos(_ sender: Any?)
    func dtTakePhoto(_ sender: Any?)
    func dtChoosePhoto(_ sender: Any?)
    func dtDrawSignature(_ sender: Any?)
    func dtEditPicture(_ sender: Any?)
    func dtRemovePicture(_ sender: Any?)
    // View
    /// The item's `representedObject` is a `SidebarTab` raw value.
    func dtShowSidebarTab(_ sender: Any?)
    func dtZoomIn(_ sender: Any?)
    func dtZoomOut(_ sender: Any?)
    func dtActualSize(_ sender: Any?)
    func dtZoomToFit(_ sender: Any?)
    func dtTogglePrintedPreview(_ sender: Any?)
    /// The item's `representedObject` is a `Panel` raw value, or nil for the whole card.
    func dtShowPanel(_ sender: Any?)
    func dtToggleBlackLight(_ sender: Any?)
    func dtToggleTilt(_ sender: Any?)
    func dtToggleRulers(_ sender: Any?)
    func dtToggleGuides(_ sender: Any?)
    func dtToggleSnapping(_ sender: Any?)
    func dtClearGuides(_ sender: Any?)
    func dtToggleSafeArea(_ sender: Any?)
    func dtToggleBleed(_ sender: Any?)
    func dtToggleZones(_ sender: Any?)
    /// The item's `representedObject` is a `LengthUnit` raw value.
    func dtSetUnits(_ sender: Any?)
    // Help
    func dtShowShortcuts(_ sender: Any?)
    /// The app delegate's.
    func showAcceptableUse(_ sender: Any?)
    // DogTags (the app delegate)
    func showAboutWindow(_ sender: Any?)
    func checkForUpdates(_ sender: Any?)
    func showSettings(_ sender: Any?)
}

/// Undo and Redo, which AppKit's responders (the window, text views) answer; declared so the menu bar can name them.
@objc protocol UndoCommands {
    func undo(_ sender: Any?)
    func redo(_ sender: Any?)
}

/// Which edge or center Arrange ▸ Align lines the selection up on (the menu items' tags).
enum AlignEdge: Int, CaseIterable {
    case left, center, right, top, middle, bottom

    var title: String {
        switch self {
        case .left: "Left Edges"
        case .center: "Centers"
        case .right: "Right Edges"
        case .top: "Top Edges"
        case .middle: "Middles"
        case .bottom: "Bottom Edges"
        }
    }
}

/// The menu bar. Every command lives here (the window has no menus of its own), so every toolbar control has a menu
/// item too.
enum MenuBuilder {
    static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(appMenu()))
        main.addItem(submenu(fileMenu()))
        main.addItem(submenu(editMenu()))
        main.addItem(submenu(insertMenu()))
        main.addItem(submenu(arrangeMenu()))
        main.addItem(submenu(cardMenu()))
        main.addItem(submenu(dataMenu()))
        main.addItem(submenu(viewMenu()))
        let window = windowMenu()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = helpMenu()
        main.addItem(submenu(help))
        NSApp.helpMenu = help
        return main
    }

    // MARK: Menus

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: "DogTags")
        menu.addItem(item("About DogTags", #selector(BadgeCommands.showAboutWindow(_:))))
        menu.addItem(item("Check for Updates…", #selector(BadgeCommands.checkForUpdates(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(BadgeCommands.showSettings(_:)), ","))
        menu.addItem(.separator())
        let services = NSMenu(title: "Services")
        menu.addItem(submenu(services))
        NSApp.servicesMenu = services
        menu.addItem(.separator())
        menu.addItem(item("Hide DogTags", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Quit DogTags", #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(item("New", #selector(NSDocumentController.newDocument(_:)), "n"))
        menu.addItem(item("New from Template…", #selector(BadgeCommands.dtNewFromTemplate(_:)), "n", [.command, .shift]))
        menu.addItem(item("Open…", #selector(NSDocumentController.openDocument(_:)), "o"))
        // AppKit puts Open Recent after Open… itself, so one built here would make two.
        menu.addItem(.separator())
        menu.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        menu.addItem(item("Save…", #selector(NSDocument.save(_:)), "s"))
        menu.addItem(item("Duplicate", #selector(NSDocument.duplicate(_:)), "s", [.command, .shift]))
        menu.addItem(item("Rename…", #selector(NSDocument.rename(_:))))
        menu.addItem(item("Move To…", #selector(NSDocument.move(_:))))
        menu.addItem(item("Revert to Saved", #selector(NSDocument.revertToSaved(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Export as PDF…", #selector(BadgeCommands.dtExportPDF(_:)), "e", [.command, .option]))
        menu.addItem(item("Export as PNG…", #selector(BadgeCommands.dtExportPNG(_:))))
        menu.addItem(item("Export Wallet Passes…", #selector(BadgeCommands.dtExportPasses(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Print Badges…", #selector(NSDocument.printDocument(_:)), "p"))
        menu.addItem(item("Print on Sheets…", #selector(BadgeCommands.dtPrintSheets(_:)), "p", [.command, .option]))
        menu.addItem(item("Print Directly…", #selector(BadgeCommands.dtPrintDirectly(_:)), "p", [.command, .shift]))
        menu.addItem(item("Encode Smart Cards…", #selector(BadgeCommands.dtEncodeChips(_:))))
        menu.addItem(item("Print History", #selector(BadgeCommands.dtShowPrintHistory(_:))))
        menu.addItem(item("Printer Doctor", #selector(BadgeCommands.showPrinterDoctor(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Verify Badge", #selector(BadgeCommands.showVerifyBadge(_:))))
        menu.addItem(item("Signing Keys", #selector(BadgeCommands.showSigningKeys(_:))))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", #selector(UndoCommands.undo(_:)), "z"))
        menu.addItem(item("Redo", #selector(UndoCommands.redo(_:)), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(item("Delete", #selector(NSText.delete(_:))))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        menu.addItem(item("Deselect All", #selector(BadgeCommands.dtDeselectAll(_:)), "a", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Duplicate", #selector(BadgeCommands.dtDuplicate(_:)), "d"))
        menu.addItem(.separator())

        // ⌘; and ⇧⌘; (the same keys as ⌘:) belong to View ▸ Show Guides and Snap to Guides.
        let spelling = NSMenu(title: "Spelling and Grammar")
        spelling.addItem(item("Show Spelling and Grammar", #selector(NSText.showGuessPanel(_:))))
        spelling.addItem(item("Check Document Now", #selector(NSText.checkSpelling(_:))))
        spelling.addItem(.separator())
        spelling.addItem(item("Check Spelling While Typing", #selector(NSTextView.toggleContinuousSpellChecking(_:))))
        spelling.addItem(item("Check Grammar With Spelling", #selector(NSTextView.toggleGrammarChecking(_:))))
        spelling.addItem(item("Correct Spelling Automatically", #selector(NSTextView.toggleAutomaticSpellingCorrection(_:))))
        menu.addItem(submenu(spelling))

        let substitutions = NSMenu(title: "Substitutions")
        substitutions.addItem(item("Show Substitutions", #selector(NSTextView.orderFrontSubstitutionsPanel(_:))))
        substitutions.addItem(.separator())
        substitutions.addItem(item("Smart Copy/Paste", #selector(NSTextView.toggleSmartInsertDelete(_:))))
        substitutions.addItem(item("Smart Quotes", #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:))))
        substitutions.addItem(item("Smart Dashes", #selector(NSTextView.toggleAutomaticDashSubstitution(_:))))
        substitutions.addItem(item("Text Replacement", #selector(NSTextView.toggleAutomaticTextReplacement(_:))))
        menu.addItem(submenu(substitutions))

        let transformations = NSMenu(title: "Transformations")
        transformations.addItem(item("Make Upper Case", #selector(NSResponder.uppercaseWord(_:))))
        transformations.addItem(item("Make Lower Case", #selector(NSResponder.lowercaseWord(_:))))
        transformations.addItem(item("Capitalize", #selector(NSResponder.capitalizeWord(_:))))
        menu.addItem(submenu(transformations))

        let speech = NSMenu(title: "Speech")
        speech.addItem(item("Start Speaking", #selector(NSTextView.startSpeaking(_:))))
        speech.addItem(item("Stop Speaking", #selector(NSTextView.stopSpeaking(_:))))
        menu.addItem(submenu(speech))
        return menu
    }

    private static func insertMenu() -> NSMenu {
        let menu = NSMenu(title: "Insert")
        menu.addItem(item("Text", #selector(BadgeCommands.dtInsertText(_:)), "t", [.command, .shift]))
        menu.addItem(item("Image…", #selector(BadgeCommands.dtInsertImage(_:)), "i", [.command, .shift]))
        let shapes = NSMenu(title: "Shape")
        for kind in ShapeKind.allCases {
            let shape = item(kind.title, #selector(BadgeCommands.dtInsertShape(_:)))
            shape.representedObject = kind.rawValue
            shape.image = NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: nil)
            shapes.addItem(shape)
        }
        menu.addItem(submenu(shapes))
        let barcodes = NSMenu(title: "Barcode")
        for symbology in Symbology.allCases {
            if symbology == .code128 || symbology == .ean13 { barcodes.addItem(.separator()) }
            let barcode = item(symbology.title, #selector(BadgeCommands.dtInsertBarcode(_:)))
            barcode.representedObject = symbology.rawValue
            barcodes.addItem(barcode)
        }
        barcodes.addItem(.separator())
        barcodes.addItem(item("Contact Card for Phones", #selector(BadgeCommands.dtInsertContactCard(_:))))
        menu.addItem(submenu(barcodes))
        menu.addItem(.separator())
        for kind in PlaceholderKind.allCases {
            let placeholder = item("\(kind.title) Placeholder", #selector(BadgeCommands.dtInsertPlaceholder(_:)))
            placeholder.representedObject = kind.rawValue
            menu.addItem(placeholder)
        }
        // Filled in with the front badge's fields as it opens.
        let fields = NSMenu(title: "Field")
        fields.delegate = FieldMenu.shared
        menu.addItem(submenu(fields))
        menu.addItem(.separator())
        let patterns = NSMenu(title: "Pattern")
        for kind in PatternKind.allCases {
            if kind == .words { patterns.addItem(.separator()) }
            let pattern = item(kind.title, #selector(BadgeCommands.dtInsertPattern(_:)))
            pattern.representedObject = kind.rawValue
            pattern.image = NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: nil)
            patterns.addItem(pattern)
        }
        menu.addItem(submenu(patterns))
        menu.addItem(item("Microtext", #selector(BadgeCommands.dtInsertMicrotext(_:))))
        menu.addItem(item("Ghost Image", #selector(BadgeCommands.dtInsertGhostImage(_:))))
        menu.addItem(item("Hologram Look", #selector(BadgeCommands.dtInsertHologram(_:))))
        menu.addItem(item("Signed Code…", #selector(BadgeCommands.dtInsertSignedCode(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Gradient Background", #selector(BadgeCommands.dtInsertGradient(_:))))
        return menu
    }

    private static func arrangeMenu() -> NSMenu {
        let menu = NSMenu(title: "Arrange")
        menu.addItem(item("Bring to Front", #selector(BadgeCommands.dtBringToFront(_:)), "]", [.command, .shift]))
        menu.addItem(item("Bring Forward", #selector(BadgeCommands.dtBringForward(_:)), "]", [.command, .option]))
        menu.addItem(item("Send Backward", #selector(BadgeCommands.dtSendBackward(_:)), "[", [.command, .option]))
        menu.addItem(item("Send to Back", #selector(BadgeCommands.dtSendToBack(_:)), "[", [.command, .shift]))
        menu.addItem(.separator())
        let align = NSMenu(title: "Align")
        for edge in AlignEdge.allCases {
            if edge == .top { align.addItem(.separator()) }
            let entry = item(edge.title, #selector(BadgeCommands.dtAlign(_:)))
            entry.tag = edge.rawValue
            align.addItem(entry)
        }
        menu.addItem(submenu(align))
        let distribute = NSMenu(title: "Distribute")
        let across = item("Horizontally", #selector(BadgeCommands.dtDistribute(_:)))
        across.tag = 0
        distribute.addItem(across)
        let down = item("Vertically", #selector(BadgeCommands.dtDistribute(_:)))
        down.tag = 1
        distribute.addItem(down)
        menu.addItem(submenu(distribute))
        menu.addItem(.separator())
        menu.addItem(item("Flip Horizontally", #selector(BadgeCommands.dtFlipHorizontally(_:))))
        menu.addItem(item("Flip Vertically", #selector(BadgeCommands.dtFlipVertically(_:))))
        menu.addItem(item("Rotate Left", #selector(BadgeCommands.dtRotateLeft(_:))))
        menu.addItem(item("Rotate Right", #selector(BadgeCommands.dtRotateRight(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Group", #selector(BadgeCommands.dtGroup(_:)), "g", [.command, .option]))
        menu.addItem(item("Ungroup", #selector(BadgeCommands.dtUngroup(_:)), "g", [.command, .option, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Lock", #selector(BadgeCommands.dtLock(_:)), "l"))
        menu.addItem(item("Unlock All", #selector(BadgeCommands.dtUnlockAll(_:)), "l", [.command, .option]))
        menu.addItem(item("Hide", #selector(BadgeCommands.dtHide(_:))))
        menu.addItem(item("Show All Layers", #selector(BadgeCommands.dtShowAllLayers(_:))))
        return menu
    }

    private static func cardMenu() -> NSMenu {
        let menu = NSMenu(title: "Card")
        menu.addItem(item("Front", #selector(BadgeCommands.dtShowFront(_:)), "1"))
        menu.addItem(item("Back", #selector(BadgeCommands.dtShowBack(_:)), "2"))
        menu.addItem(item("Add Back Side", #selector(BadgeCommands.dtToggleBackSide(_:))))
        menu.addItem(.separator())
        let size = NSMenu(title: "Card Size")
        for stock in CardStock.standard {
            let entry = item(stock.name, #selector(BadgeCommands.dtSetCardStock(_:)))
            entry.representedObject = stock.id
            size.addItem(entry)
        }
        size.addItem(.separator())
        size.addItem(item("Custom Size…", #selector(BadgeCommands.dtCustomCardSize(_:))))
        menu.addItem(submenu(size))
        let orientation = NSMenu(title: "Orientation")
        for value in Orientation.allCases {
            let entry = item(value.title, #selector(BadgeCommands.dtSetOrientation(_:)))
            entry.representedObject = value.rawValue
            orientation.addItem(entry)
        }
        menu.addItem(submenu(orientation))
        menu.addItem(.separator())
        let zones = NSMenu(title: "Zones")
        for kind in ZoneKind.allCases {
            let entry = item(kind.title, #selector(BadgeCommands.dtToggleZone(_:)))
            entry.representedObject = kind.rawValue
            zones.addItem(entry)
        }
        menu.addItem(submenu(zones))
        menu.addItem(item("Magnetic Stripe…", #selector(BadgeCommands.dtEditStripe(_:))))
        menu.addItem(item("Smart Card…", #selector(BadgeCommands.dtEditChip(_:))))
        menu.addItem(item("Wallet Pass…", #selector(BadgeCommands.dtEditPass(_:))))
        return menu
    }

    private static func dataMenu() -> NSMenu {
        let menu = NSMenu(title: "Data")
        menu.addItem(item("Edit Fields…", #selector(BadgeCommands.dtEditFields(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Add Record", #selector(BadgeCommands.dtAddRecord(_:)), "k"))
        menu.addItem(item("Duplicate Record", #selector(BadgeCommands.dtDuplicateRecords(_:))))
        menu.addItem(item("Delete Record", #selector(BadgeCommands.dtDeleteRecords(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Show Next Record", #selector(BadgeCommands.dtShowNextRecord(_:)), "\u{F703}", [.command, .option]))
        menu.addItem(item("Show Previous Record", #selector(BadgeCommands.dtShowPreviousRecord(_:)), "\u{F702}", [.command, .option]))
        menu.addItem(item("Show Design", #selector(BadgeCommands.dtShowDesign(_:)), "d", [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Import Records…", #selector(BadgeCommands.dtImportRecords(_:)), "i", [.command, .control]))
        menu.addItem(item("Export Records…", #selector(BadgeCommands.dtExportRecords(_:))))
        menu.addItem(item("Link to File…", #selector(BadgeCommands.dtLinkFile(_:))))
        menu.addItem(item("Link to Database…", #selector(BadgeCommands.dtLinkDatabase(_:))))
        menu.addItem(item("Refresh Records", #selector(BadgeCommands.dtRefreshLinkedFile(_:)), "r", [.command, .option]))
        menu.addItem(item("Unlink Records", #selector(BadgeCommands.dtUnlinkFile(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Match Photos…", #selector(BadgeCommands.dtMatchPhotos(_:))))
        menu.addItem(item("Take Photo…", #selector(BadgeCommands.dtTakePhoto(_:))))
        menu.addItem(item("Choose Photo…", #selector(BadgeCommands.dtChoosePhoto(_:))))
        menu.addItem(item("Draw Signature…", #selector(BadgeCommands.dtDrawSignature(_:))))
        menu.addItem(item("Edit Picture…", #selector(BadgeCommands.dtEditPicture(_:))))
        menu.addItem(item("Remove Picture", #selector(BadgeCommands.dtRemovePicture(_:))))
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        for tab in SidebarTab.allCases {
            let entry = item(tab.title, #selector(BadgeCommands.dtShowSidebarTab(_:)), tab == .layers ? "1" : "2", [.command, .option])
            entry.representedObject = tab.rawValue
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        menu.addItem(item("Zoom In", #selector(BadgeCommands.dtZoomIn(_:)), "+"))
        menu.addItem(item("Zoom Out", #selector(BadgeCommands.dtZoomOut(_:)), "-"))
        menu.addItem(item("Actual Size", #selector(BadgeCommands.dtActualSize(_:)), "0"))
        menu.addItem(item("Zoom to Fit", #selector(BadgeCommands.dtZoomToFit(_:)), "0", [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Preview as Printed", #selector(BadgeCommands.dtTogglePrintedPreview(_:)), "p", [.command, .control]))
        let panels = NSMenu(title: "Show Panel")
        for panel in [Panel?.none, .color, .resinBlack, .dyeBlack, .overlay] {
            let entry = item(panel?.title ?? "Whole Card", #selector(BadgeCommands.dtShowPanel(_:)))
            entry.representedObject = panel?.rawValue
            panels.addItem(entry)
        }
        menu.addItem(submenu(panels))
        menu.addItem(item("Preview in Black Light", #selector(BadgeCommands.dtToggleBlackLight(_:)), "b", [.command, .control]))
        menu.addItem(item("Preview Tilting", #selector(BadgeCommands.dtToggleTilt(_:)), "t", [.command, .control]))
        menu.addItem(.separator())
        menu.addItem(item("Show Rulers", #selector(BadgeCommands.dtToggleRulers(_:)), "r"))
        menu.addItem(item("Show Guides", #selector(BadgeCommands.dtToggleGuides(_:)), ";"))
        menu.addItem(item("Snap to Guides", #selector(BadgeCommands.dtToggleSnapping(_:)), ";", [.command, .shift]))
        menu.addItem(item("Clear Guides", #selector(BadgeCommands.dtClearGuides(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Show Safe Area", #selector(BadgeCommands.dtToggleSafeArea(_:))))
        menu.addItem(item("Show Bleed", #selector(BadgeCommands.dtToggleBleed(_:))))
        menu.addItem(item("Show Zones", #selector(BadgeCommands.dtToggleZones(_:))))
        let units = NSMenu(title: "Units")
        for unit in LengthUnit.allCases {
            let entry = item(unit.title, #selector(BadgeCommands.dtSetUnits(_:)))
            entry.representedObject = unit.rawValue
            units.addItem(entry)
        }
        menu.addItem(submenu(units))
        menu.addItem(.separator())
        menu.addItem(item("Show Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]))
        menu.addItem(item("Show Inspector", #selector(NSSplitViewController.toggleInspector(_:)), "i", [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Show Toolbar", #selector(NSWindow.toggleToolbarShown(_:)), "t", [.command, .option]))
        menu.addItem(item("Customize Toolbar…", #selector(NSWindow.runToolbarCustomizationPalette(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }

    private static func helpMenu() -> NSMenu {
        let menu = NSMenu(title: "Help")
        menu.addItem(item("Keyboard Shortcuts", #selector(BadgeCommands.dtShowShortcuts(_:)), "/"))
        menu.addItem(item("Acceptable Use", #selector(BadgeCommands.showAcceptableUse(_:))))
        return menu
    }

    /// Fills Insert ▸ Field with the fields of the badge in front.
    private final class FieldMenu: NSObject, NSMenuDelegate {
        static let shared = FieldMenu()

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            let window = NSApp.mainWindow?.windowController as? BadgeWindowController
            for field in window?.controller.data.fields ?? [] {
                let entry = MenuBuilder.item(field.name, #selector(BadgeCommands.dtInsertField(_:)))
                entry.representedObject = field.id.uuidString
                entry.image = NSImage(systemSymbolName: field.kind.symbolName, accessibilityDescription: nil)
                menu.addItem(entry)
            }
            if menu.items.isEmpty { menu.addItem(MenuBuilder.item("No Fields", nil)) }
            menu.addItem(.separator())
            menu.addItem(MenuBuilder.item("Edit Fields…", #selector(BadgeCommands.dtEditFields(_:))))
        }
    }

    // MARK: Building

    static func item(_ title: String, _ action: Selector?, _ key: String = "",
                     _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = modifiers }
        return item
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}
