import Foundation

/// The card printers DogTags knows, and what their drivers' settings mean: a JSON file for each maker in
/// `Resources/Printers`, described in `PRINTERS.md`. A printer that isn't here still prints, with its driver's own settings.
public struct PrinterCatalog: Hashable, Sendable {
    public var makers: [PrinterMaker]

    public init(makers: [PrinterMaker]) {
        self.makers = makers
    }
}

public struct PrinterMaker: Hashable, Identifiable, Codable, Sendable {
    /// The file's name: "idp".
    public var id: String
    public var name: String
    /// What drivers and printers write for the maker's name, any case: ["IDP"].
    public var matches: [String]
    /// USB vendor ids, for a printer that's plugged in with no driver.
    public var usbVendors: [Int]
    public var drivers: [PrinterDriver]
    /// DogTags' own drivers for its printers, each with a `language`. Their settings' keywords and choices are DogTags' own words.
    public var direct: [PrinterDriver]
    public var models: [PrinterModel]
    /// Whether it makes office or label printers too, so one that isn't in `models` is left alone rather than taken for a card printer.
    public var alsoMakesOtherPrinters: Bool

    public init(id: String, name: String, matches: [String], usbVendors: [Int] = [], drivers: [PrinterDriver] = [], models: [PrinterModel] = [],
                alsoMakesOtherPrinters: Bool = false, direct: [PrinterDriver] = []) {
        self.id = id
        self.name = name
        self.matches = matches
        self.usbVendors = usbVendors
        self.drivers = drivers
        self.direct = direct
        self.models = models
        self.alsoMakesOtherPrinters = alsoMakesOtherPrinters
    }
}

/// How sure DogTags is of what it says about a driver or a printer.
public enum PrinterEvidence: String, CaseIterable, Codable, Sendable {
    /// Cards were printed and looked at.
    case printed
    /// The driver itself was run or its description read, but no card was printed.
    case driver
    /// From the maker's own guide or product page.
    case guide
}

/// A maker's macOS driver.
public struct PrinterDriver: Hashable, Identifiable, Codable, Sendable {
    public enum Architecture: String, CaseIterable, Codable, Sendable { case arm64, x86_64 }

    public var id: String
    public var name: String
    /// The maker's own page to get it from. DogTags opens it in the browser and never downloads it.
    public var page: URL?
    /// The version all this was checked with.
    public var version: String?
    /// What its programs run on; nil when that isn't known. Intel-only ones need Rosetta.
    public var architectures: [Architecture]?
    /// The macOS versions the maker lists: "12", "15.4".
    public var minimumSystem: String?
    public var maximumSystem: String?
    public var evidence: PrinterEvidence
    public var settings: [DriverSetting]
    /// How it picks what prints in resin black; nil when that isn't known, and pages then go to it as they are.
    public var resin: ResinRule?
    /// Options every card needs to come out right, by the driver's words: for one side, and for both.
    public var oneSided: [String: String]
    public var twoSided: [String: String]
    /// Things worth knowing before choosing or using it, a sentence each.
    public var notes: [String]
    /// False when the ribbon levels it gives macOS are made up, so nothing is said about them; nil when that isn't known.
    public var reportsSupplies: Bool?
    /// What DogTags speaks to the printer, for one of its own drivers; nil for a maker's.
    public var language: DirectLanguage?

    public init(id: String, name: String, page: URL? = nil, version: String? = nil, architectures: [Architecture]? = nil,
                minimumSystem: String? = nil, maximumSystem: String? = nil, evidence: PrinterEvidence = .guide, settings: [DriverSetting] = [],
                resin: ResinRule? = nil, oneSided: [String: String] = [:], twoSided: [String: String] = [:], notes: [String] = [],
                reportsSupplies: Bool? = nil, language: DirectLanguage? = nil) {
        self.id = id
        self.name = name
        self.page = page
        self.version = version
        self.architectures = architectures
        self.minimumSystem = minimumSystem
        self.maximumSystem = maximumSystem
        self.evidence = evidence
        self.settings = settings
        self.resin = resin
        self.oneSided = oneSided
        self.twoSided = twoSided
        self.notes = notes
        self.reportsSupplies = reportsSupplies
        self.language = language
    }
}

/// How a driver that's sent one color picture a side decides what prints with the resin black panel.
public struct ResinRule: Hashable, Codable, Sendable {
    /// A dot prints in resin when its red, green and blue are all at or below this (0 to 255). 0 is pure black alone.
    public var threshold: Int

    public init(threshold: Int) { self.threshold = min(max(threshold, 0), 254) }

    /// The darkest shade that's sure to stay off the resin panel: a little past the threshold, for drivers that adjust colors first.
    public var lift: Int { min(threshold + 9, 255) }
}

/// What a driver's option is for, in DogTags' terms.
public enum SettingRole: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    /// The ribbon that's in the printer.
    case ribbon
    /// What the ribbon prints on the back, for drivers that ask about it apart from the front.
    case backColors
    /// The make of ribbon, for drivers that match their colors to it.
    case ribbonGrade
    /// What prints black: resin, colors, or both.
    case black
    /// Where the clear coat goes on the front, and on the back.
    case frontCoat, backCoat
    /// Finer and slower, or quicker.
    case quality
    /// The maker's watermark, printed with the clear coat.
    case watermark
    /// The tray or slot the card is fed from.
    case tray
    /// What the card is made of, for inkjets.
    case material
    /// Tracks of a magnetic stripe to write as the card prints. The value is the track's text, not one of a list of choices.
    case track1, track2, track3

    public var title: String {
        switch self {
        case .ribbon: "Ribbon"
        case .backColors: "Colors, Back"
        case .ribbonGrade: "Ribbon Type"
        case .black: "Black"
        case .frontCoat: "Clear Coat, Front"
        case .backCoat: "Clear Coat, Back"
        case .quality: "Quality"
        case .watermark: "Watermark"
        case .tray: "Tray"
        case .material: "Card Material"
        case .track1: "Track 1"
        case .track2: "Track 2"
        case .track3: "Track 3"
        }
    }
}

/// A driver's option, and what its choices mean.
public struct DriverSetting: Hashable, Codable, Sendable {
    public var role: SettingRole
    /// The driver's word for the option: "SmartRibbon".
    public var keyword: String
    public var choices: [DriverChoice]

    public init(role: SettingRole, keyword: String, choices: [DriverChoice] = []) {
        self.role = role
        self.keyword = keyword
        self.choices = choices
    }
}

/// One of an option's choices. Only the ones in the catalog are offered, so one that doesn't work is left out (and said in the notes).
public struct DriverChoice: Hashable, Identifiable, Codable, Sendable {
    /// The driver's word: "YMCKO".
    public var id: String
    /// In DogTags' words: "Color, black and clear coat (YMCKO)".
    public var title: String
    /// The panels a ribbon prints on the front and on the back.
    public var front: [Panel]?
    public var back: [Panel]?
    /// The color of a ribbon whose resin isn't black, about: "#C4212F".
    public var ink: String?
    /// What a choice of black does.
    public var black: BlackUse?
    /// The areas a choice of clear coat leaves bare; an empty list coats the whole card.
    public var bare: [CoatGap]?
    /// Other options this choice needs set with it, by the driver's words.
    public var also: [String: String]?

    public init(id: String, title: String, front: [Panel]? = nil, back: [Panel]? = nil, black: BlackUse? = nil, bare: [CoatGap]? = nil,
                also: [String: String]? = nil, ink: String? = nil) {
        self.id = id
        self.title = title
        self.front = front
        self.back = back
        self.black = black
        self.bare = bare
        self.also = also
        self.ink = ink
    }
}

/// What a ribbon's panels put on a card.
public enum Panel: String, Codable, CaseIterable, Sendable {
    /// Yellow, magenta and cyan dyes, together.
    case color
    case resinBlack
    /// A black dye, for photos in shades of gray.
    case dyeBlack
    /// The clear coat.
    case overlay
    case uv
    /// Silver, gold or pearl.
    case metallic

    public var title: String {
        switch self {
        case .color: "Color"
        case .resinBlack: "Resin Black"
        case .dyeBlack: "Dye Black"
        case .overlay: "Clear Coat"
        case .uv: "UV"
        case .metallic: "Metallic"
        }
    }

    /// The panel that prints a layer's channel; nil for layers that are never printed.
    public init?(_ channel: PrintChannel) {
        switch channel {
        case .color: self = .color
        case .resinBlack: self = .resinBlack
        case .uv: self = .uv
        case .overlayMask: self = .overlay
        case .metallic: self = .metallic
        case .previewOnly: return nil
        }
    }
}

/// How black areas are printed.
public enum BlackUse: String, CaseIterable, Codable, Sendable {
    /// In resin, with the color panels under it.
    case resinOverColor
    /// In resin alone: the sharpest.
    case resinOnly
    /// With the color panels alone: soft, and dark brown rather than black.
    case color
}

/// A part of the card a clear coat can leave bare.
public enum CoatGap: String, CaseIterable, Codable, Sendable {
    case magneticStripe, chip, everything
}

public struct PrinterModel: Hashable, Identifiable, Codable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        /// Prints on plastic cards, one at a time.
        case card
        /// An inkjet with a tray for cards.
        case inkjetTray
    }

    public enum Method: String, CaseIterable, Codable, Sendable { case dyeSublimation, retransfer, resin, rewritable, inkjet }

    public var id: String
    public var name: String
    /// The name on it when it isn't its maker's, for a printer that's sold under another: "AlphaCard".
    public var brand: String?
    /// What a driver or the printer itself calls it, any case: ["SMART-21"].
    public var matches: [String]
    public var kind: Kind
    public var method: Method
    public var dotsPerInch: Double
    /// 2 when it turns the card over by itself.
    public var sides: Int
    /// Whether it's sold both with and without the part that turns cards over, and nothing it says tells which: `sides` is 1 then,
    /// and only someone who has the printer can say.
    public var sidesVary: Bool
    /// The `CardStock` ids it takes.
    public var cards: [String]
    /// The edge it leaves unprinted, in millimeters; 0 prints to the edge.
    public var margin: Double
    /// The id of its driver in the maker's file; nil when there isn't one for macOS.
    public var driver: String?
    /// How DogTags prints to it by itself; nil when it can't.
    public var direct: DirectSupport?
    public var evidence: PrinterEvidence
    public var notes: [String]

    public init(id: String, name: String, matches: [String], kind: Kind = .card, method: Method = .dyeSublimation, dotsPerInch: Double = 300,
                sides: Int = 1, cards: [String] = ["cr80"], margin: Double = 0, driver: String? = nil, evidence: PrinterEvidence = .guide,
                notes: [String] = [], sidesVary: Bool = false, brand: String? = nil, direct: DirectSupport? = nil) {
        self.id = id
        self.name = name
        self.matches = matches
        self.kind = kind
        self.method = method
        self.dotsPerInch = dotsPerInch
        self.sides = sides
        self.sidesVary = sidesVary
        self.brand = brand
        self.cards = cards
        self.margin = margin
        self.driver = driver
        self.direct = direct
        self.evidence = evidence
        self.notes = notes
    }
}
