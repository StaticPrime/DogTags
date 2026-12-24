import CoreGraphics
import Foundation

/// A printer as DogTags prints to it: what its driver offers, put together with what the catalog knows.
public struct PrinterProfile: Hashable, Sendable {
    /// The settings shown for the printer: those in the catalog that its driver has too, with the choices both know.
    public struct Setting: Hashable, Identifiable, Sendable {
        public var role: SettingRole
        public var keyword: String
        public var choices: [DriverChoice]
        /// The driver's own default, when it's one of `choices`.
        public var defaultChoice: String?

        public var id: SettingRole { role }

        public init(role: SettingRole, keyword: String, choices: [DriverChoice], defaultChoice: String? = nil) {
            self.role = role
            self.keyword = keyword
            self.choices = choices
            self.defaultChoice = defaultChoice
        }
    }

    public var name: String
    public var match: CatalogMatch?
    public var description: PrinterDescription?
    public var settings: [Setting]

    public init(name: String, match: CatalogMatch? = nil, description: PrinterDescription? = nil, settings: [Setting] = []) {
        self.name = name
        self.match = match
        self.description = description
        self.settings = settings
    }

    /// Whether it prints on cards rather than paper.
    public var isCardPrinter: Bool { match?.model?.kind == .card }
    /// Whether it turns cards over by itself.
    public var printsBothSides: Bool { (match?.model?.sides ?? 1) > 1 }

    public func setting(_ role: SettingRole) -> Setting? { settings.first { $0.role == role } }
}

/// What someone chose for a printer: a driver's choice for each setting. Settings left out keep the driver's default.
public struct PrinterChoices: Hashable, Codable, Sendable {
    public var values: [SettingRole: String]

    public init(_ values: [SettingRole: String] = [:]) { self.values = values }

    public subscript(role: SettingRole) -> String? {
        get { values[role] }
        set { values[role] = newValue }
    }
}

/// How a card is drawn for a printer.
public struct CardPlan: Hashable, Sendable {
    public var dotsPerInch: Double
    /// The panels each side gets from the ribbon.
    public var front: Set<Panel>
    public var back: Set<Panel>
    /// Nil when how the driver picks its blacks isn't known: pages then go to it as vectors, with resin layers in pure black.
    public var resin: ResinRule?
    public var black: BlackUse
    /// The edge the printer leaves bare, in millimeters.
    public var margin: Double
    /// What the clear coat leaves bare on each side.
    public var frontGaps: [CoatGap]
    public var backGaps: [CoatGap]

    public init(dotsPerInch: Double = 300, front: Set<Panel> = [.color, .resinBlack, .overlay], back: Set<Panel> = [.color, .resinBlack, .overlay],
                resin: ResinRule? = nil, black: BlackUse = .resinOverColor, margin: Double = 0, frontGaps: [CoatGap] = [], backGaps: [CoatGap] = []) {
        self.dotsPerInch = dotsPerInch
        self.front = front
        self.back = back
        self.resin = resin
        self.black = black
        self.margin = margin
        self.frontGaps = frontGaps
        self.backGaps = backGaps
    }

    public func panels(on side: SideKind) -> Set<Panel> { side == .front ? front : back }
    public func gaps(on side: SideKind) -> [CoatGap] { side == .front ? frontGaps : backGaps }

    /// What becomes of a layer on a printer that takes one picture a side, as every maker's macOS driver does: colors and resin
    /// black print, and the other panels can't be reached, so those layers do what their `fallback` says.
    public func prints(_ channel: PrintChannel, fallback: ChannelFallback) -> Bool {
        switch channel {
        case .color, .resinBlack: true
        case .uv, .overlayMask, .metallic: fallback == .printInColor
        case .previewOnly: false
        }
    }
}

extension PrinterProfile {
    // PLACEHOLDER (catalog worker)
    /// Puts a printer's description together with what the catalog says of it.
    public static func make(name: String, description: PrinterDescription?, address: String? = nil, catalog: PrinterCatalog = .standard) -> PrinterProfile {
        PrinterProfile(name: name, description: description)
    }

    // PLACEHOLDER (catalog worker)
    /// The options to send with a print, by the driver's words: the choices, what they need set with them, and what one or both
    /// sides need. Only options and choices the driver has, except tracks.
    public func options(for choices: PrinterChoices, sides: [SideKind]) -> [String: String] { [:] }

    // PLACEHOLDER (catalog worker)
    /// How cards are drawn for the printer with these choices; nil for a printer that isn't a known card printer.
    public func plan(for choices: PrinterChoices) -> CardPlan? { nil }

    // PLACEHOLDER (catalog worker)
    /// The choices a print's options stand for, the other way round from `options(for:sides:)`, for options set somewhere else.
    public func choices(from options: [String: String]) -> PrinterChoices { PrinterChoices() }
}
