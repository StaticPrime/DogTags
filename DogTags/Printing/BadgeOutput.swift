import AppKit
import DogTagsKit
import ImageIO
import UniformTypeIdentifiers

/// Which sides of the card an export or a print covers.
nonisolated enum OutputSides: String, CaseIterable, Sendable {
    case front, back, both

    var title: String {
        switch self {
        case .front: "Front"
        case .back: "Back"
        case .both: "Both"
        }
    }

    /// The usual choice for a design: both sides when it has a back.
    static func standard(for design: BadgeDesign) -> OutputSides { design.isDoubleSided ? .both : .front }

    /// Whether a design has what this choice covers: a card with no back has only its front.
    func isAvailable(in design: BadgeDesign) -> Bool { self == .front || design.isDoubleSided }

    /// The sides this covers on a design, front first. A choice the design can't offer falls back to its front.
    func sides(of design: BadgeDesign) -> [SideKind] {
        guard isAvailable(in: design) else { return [.front] }
        switch self {
        case .front: return [.front]
        case .back: return [.back]
        case .both: return design.sides
        }
    }

    /// The choice that covers these sides.
    init(covering sides: [SideKind]) {
        switch (sides.contains(.front), sides.contains(.back)) {
        case (true, true): self = .both
        case (false, true): self = .back
        default: self = .front
        }
    }
}

/// What exports write: file names, PDFs and PNGs, all drawn by the card renderer.
nonisolated enum BadgeExport {
    /// The resolutions PNGs are offered at, in dots per inch.
    static let resolutions: [Double] = [300, 600]

    /// A badge's name for the files made from it: the document's name without its extension.
    @MainActor static func baseName(of document: NSDocument?) -> String {
        var name = document?.displayName ?? "Badge"
        if name.lowercased().hasSuffix(".\(BadgeFile.fileExtension)") { name = (name as NSString).deletingPathExtension }
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return name.isEmpty ? "Badge" : name
    }

    /// The name for one side of a badge saved on its own: "Name – Front.png".
    static func fileName(_ base: String, side: SideKind, fileExtension: String) -> String {
        "\(base) – \(side.title).\(fileExtension)"
    }

    /// The design's sides as a PDF, a page each, with the bleed all round when it's included.
    static func pdfData(of sides: [SideKind], in design: BadgeDesign, assets: AssetStore, includesBleed: Bool) -> Data {
        var options = RenderOptions.print
        if includesBleed { options.bleed = design.margins.bleed }
        return CardRenderer.pdfData(of: sides, in: design, assets: assets, options: options)
    }

    /// A side as a PNG at `dpi`, its rounded corners transparent. The resolution is recorded in the file, so it opens
    /// at the card's real size.
    static func pngData(of side: SideKind, in design: BadgeDesign, assets: AssetStore, dpi: Double) -> Data? {
        guard let image = CardRenderer.image(of: side, in: design, assets: assets, dpi: dpi, options: .print) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let properties = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// What a badge prints: whose badges, its sides, and whether the artwork runs into the bleed. The print panel's options change
/// it and the printed pages follow it, so the panel's preview keeps up.
final class BadgePrintChoices {
    /// Whose badges print. It isn't kept for the next print, which starts from who's selected then.
    var badges: BadgeChoice
    var sides: OutputSides
    var includesBleed: Bool
    /// Called after the print panel changes the sides or the bleed, so the document can remember them.
    var onChange: ((BadgePrintChoices) -> Void)?
    /// Called with the resolution of the printer chosen in the panel, each time the panel asks for its pages again.
    var printerChosen: ((Double?) -> Void)?
    /// Called when whose badges print, or which sides, has changed.
    var pagesChanged: (() -> Void)?
    /// Called when the card itself has gained or lost its back, as a test card does with its printer.
    var designChanged: ((BadgeRun) -> Void)?
    /// Called when the papers to choose from, or the one the card is on, have changed.
    var paperChanged: (() -> Void)?

    /// The print settings keys the choice is kept under. (Print settings use underscores where keys would have dots.)
    private static let sidesKey = "com_pugglesoft_DogTags_Sides"
    private static let bleedKey = "com_pugglesoft_DogTags_IncludesBleed"

    init(badges: BadgeChoice, sides: OutputSides, includesBleed: Bool) {
        self.badges = badges
        self.sides = sides
        self.includesBleed = includesBleed
    }

    /// The choice kept in a print info's settings by an earlier print or a preset; otherwise both sides of a two-sided
    /// card, and no bleed.
    convenience init(from info: NSPrintInfo, for run: BadgeRun) {
        let stored = (info.printSettings[Self.sidesKey] as? String).flatMap(OutputSides.init(rawValue:))
        let sides = stored.flatMap { $0.isAvailable(in: run.design) ? $0 : nil } ?? .standard(for: run.design)
        self.init(badges: run.standardChoice, sides: sides, includesBleed: (info.printSettings[Self.bleedKey] as? Bool) ?? false)
    }

    /// Keeps the choice in a print info's settings, so a preset saved in the print panel includes it.
    func store(in info: NSPrintInfo) {
        info.printSettings[Self.sidesKey] = sides.rawValue
        info.printSettings[Self.bleedKey] = includesBleed
    }
}
