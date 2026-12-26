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
    /// Whether it prints both sides of a card in one pass: it turns cards over by itself, and its driver has everything the catalog
    /// says that takes. Without that, a card's back would come out on a second card. False when only someone who has the printer
    /// can say (`mayPrintBothSides`): `printsBothSides(with:)` goes by their answer too.
    public var printsBothSides: Bool { (match?.model?.sides ?? 1) > 1 && driverTurnsCards }

    /// Whether it's sold both with and without the part that turns cards over, so it has to be asked: `PrinterChoices.turnsCards`.
    public var mayPrintBothSides: Bool { !printsBothSides && match?.model?.sidesVary == true && driverTurnsCards }

    /// Whether it prints both sides of a card in one pass, going by what's been said of it where the catalog can't tell.
    public func printsBothSides(with choices: PrinterChoices) -> Bool { printsBothSides || mayPrintBothSides && choices.turnsCards == true }

    /// Whether it's known how the printer's driver prints both sides, or that it can't. When it isn't, the driver's own settings
    /// decide, and none of the answers here should be taken for the printer's.
    public var knowsHowSidesPrint: Bool { isDirect || usesMakersDriver && match?.driver?.twoSided.isEmpty == false }

    /// Whether the driver has everything the catalog says printing both sides takes. Without a description to go by, it's taken to.
    private var driverTurnsCards: Bool {
        guard let description else { return true }
        guard usesMakersDriver, let needed = match?.driver?.twoSided, !needed.isEmpty else { return false }
        return needed.allSatisfy { description.option($0.key)?.offers($0.value) == true }
    }

    /// Whether the printer is set up with the driver the catalog knows, rather than a general one or AirPrint. Without a
    /// description to go by, it's taken to be.
    public var usesMakersDriver: Bool {
        guard let match, let driver = match.driver else { return false }
        guard let description else { return true }
        let known = driver.settings.filter { !$0.role.isTrack }
        if known.contains(where: { description.option($0.keyword) != nil }) { return true }
        let name = NameWords([description.manufacturer, description.nickName, description.modelName])
        return known.isEmpty && !description.isAirPrint && match.maker.matches.contains { name.contains(NameWords($0)) }
    }

    public func setting(_ role: SettingRole) -> Setting? { settings.first { $0.role == role } }

    /// What a setting is set to: the choice made, or the driver's default when there's none or the driver doesn't have it.
    public func choice(_ role: SettingRole, in choices: PrinterChoices) -> DriverChoice? {
        guard let setting = setting(role) else { return nil }
        return setting.choices.first { $0.id == choices[role] } ?? setting.choices.first { $0.id == setting.defaultChoice }
    }
}

/// What someone chose for a printer: a driver's choice for each setting. Settings left out keep the driver's default.
public struct PrinterChoices: Hashable, Codable, Sendable {
    public var values: [SettingRole: String]
    /// Whether the printer turns cards over by itself, for one that's sold both ways (`PrinterProfile.mayPrintBothSides`); nil until
    /// someone says.
    public var turnsCards: Bool?

    public init(_ values: [SettingRole: String] = [:], turnsCards: Bool? = nil) {
        self.values = values
        self.turnsCards = turnsCards
    }

    public subscript(role: SettingRole) -> String? {
        get { values[role] }
        set { values[role] = newValue }
    }

    /// Leaves out what can't be read, so choices saved by a newer DogTags keep the ones this one knows.
    public init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self), values = try saved.decode([String: String].self, forKey: .values)
        self.init(Dictionary(uniqueKeysWithValues: values.compactMap { name, value in SettingRole(rawValue: name).map { ($0, value) } }),
                  turnsCards: try? saved.decodeIfPresent(Bool.self, forKey: .turnsCards))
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
    /// For a printer DogTags drives itself, which is sent a picture for each panel: the special panels among them, whose layers print
    /// there as they're drawn. Nil for a maker's driver, which takes one picture a side and has no say in those panels.
    public var shapes: Set<Panel>?
    /// The color of the ribbon's resin, about, when it isn't black.
    public var ink: RGBAColor?

    public init(dotsPerInch: Double = 300, front: Set<Panel> = [.color, .resinBlack, .overlay], back: Set<Panel> = [.color, .resinBlack, .overlay],
                resin: ResinRule? = nil, black: BlackUse = .resinOverColor, margin: Double = 0, frontGaps: [CoatGap] = [], backGaps: [CoatGap] = [],
                shapes: Set<Panel>? = nil, ink: RGBAColor? = nil) {
        self.dotsPerInch = dotsPerInch
        self.front = front
        self.back = back
        self.resin = resin
        self.black = black
        self.margin = margin
        self.frontGaps = frontGaps
        self.backGaps = backGaps
        self.shapes = shapes
        self.ink = ink
    }

    public func panels(on side: SideKind) -> Set<Panel> { side == .front ? front : back }
    public func gaps(on side: SideKind) -> [CoatGap] { side == .front ? frontGaps : backGaps }

    /// The special panels on a side whose layers print there as they're drawn: none with a maker's driver, and only those that are on the
    /// ribbon with one of DogTags' own.
    public func shaped(on side: SideKind) -> Set<Panel> { shapes?.intersection(panels(on: side)) ?? [] }

    /// Whether a layer prints at all on a side, or with no side given, on either. Colors and resin black do. With a maker's macOS driver,
    /// which takes one picture a side, the other panels can't be reached, so those layers do what their `fallback` says. With a driver of
    /// DogTags' own, the ones it can shape print there.
    public func prints(_ channel: PrintChannel, fallback: ChannelFallback, on side: SideKind? = nil) -> Bool {
        switch channel {
        case .color, .resinBlack: true
        case .uv, .overlayMask, .metallic: fallback == .printInColor || reaches(channel, on: side)
        case .previewOnly: false
        }
    }

    /// Whether layers for a special panel are printed on it, on a side or on either.
    public func reaches(_ channel: PrintChannel, on side: SideKind? = nil) -> Bool {
        guard channel.isSpecial, let panel = Panel(channel) else { return false }
        return side.map { shaped(on: $0).contains(panel) } ?? SideKind.allCases.contains { shaped(on: $0).contains(panel) }
    }
}

// MARK: - From a description and the catalog

extension PrinterProfile {
    /// Puts a printer's description together with what the catalog says of it.
    public static func make(name: String, description: PrinterDescription?, address: String? = nil, catalog: PrinterCatalog = .standard) -> PrinterProfile {
        var profile = PrinterProfile(name: name, match: catalog.match(name: name, description: description, address: address), description: description)
        guard let description, let driver = profile.match?.driver, profile.usesMakersDriver else { return profile }
        profile.settings = driver.settings.compactMap { setting in
            // A track's text goes with a print whether or not the description lists an option for it.
            if setting.role.isTrack { return Setting(role: setting.role, keyword: setting.keyword, choices: []) }
            guard let option = description.option(setting.keyword) else { return nil }
            let choices = setting.choices.filter { option.offers($0.id) }
            guard !choices.isEmpty else { return nil }
            return Setting(role: setting.role, keyword: setting.keyword, choices: choices,
                           defaultChoice: choices.first { $0.id == option.defaultChoice }?.id)
        }
        return profile
    }
}

extension PrinterCatalog {
    /// The printer with a driver's description, trying each name the description gives it, or its queue's name when there's none.
    func match(name: String, description: PrinterDescription?, address: String?) -> CatalogMatch? {
        guard let description else { return match(PrinterIdentity(model: name, address: address)) }
        let id = description.deviceID, names = [description.nickName, description.modelName, id["MDL"] ?? id["MODEL"] ?? ""]
        let maker = description.manufacturer.isEmpty ? id["MFG"] ?? id["MANUFACTURER"] : description.manufacturer
        let matches = names.compactMap { match(PrinterIdentity(manufacturer: maker, model: $0, address: address)) }
        return matches.first { $0.model != nil } ?? matches.first
    }
}

// MARK: - Options for a print

extension PrinterProfile {
    /// The options to send with a print, by the driver's words: the choices, what they need set with them, and what one or both
    /// sides need. Only options and choices the driver has, except tracks. A printer that turns no cards over prints fronts and
    /// backs in two passes, each with these options for its own side.
    public func options(for choices: PrinterChoices, sides: [SideKind]) -> [String: String] {
        guard let driver = match?.driver, usesMakersDriver else { return [:] }
        let both = turnsCards(for: sides, with: choices), backAlone = !sides.contains(.front) && sides.contains(.back)
        var options = both ? driver.twoSided : driver.oneSided
        var chosen: [(keyword: String, choice: DriverChoice)] = []
        for setting in settings where !setting.role.isTrack {
            // Printed by itself, a card's back is the side the printer takes for the front.
            if backAlone, setting.role == .frontCoat, self.setting(.backCoat) != nil {
                guard let coat = coatOfBackAlone(in: choices), coat.id != setting.defaultChoice else { continue }
                chosen.append((setting.keyword, coat))
            } else if setting.role == .backColors {
                if both, let back = backColors(in: choices), back.id == choices[.backColors] { chosen.append((setting.keyword, back)) }
            } else if let choice = setting.choices.first(where: { $0.id == choices[setting.role] }) {
                chosen.append((setting.keyword, choice))
            }
        }
        for also in chosen.compactMap(\.choice.also) { options.merge(also) { $1 } }
        options = options.filter { description?.option($0.key)?.offers($0.value) == true }
        for (keyword, choice) in chosen { options[keyword] = choice.id }
        for setting in settings where setting.role.isTrack {
            if let text = choices[setting.role], !text.isEmpty { options[setting.keyword] = text }
        }
        return options
    }

    /// The choices a print's options stand for, the other way round from `options(for:sides:)`, for options set somewhere else.
    public func choices(from options: [String: String]) -> PrinterChoices {
        var choices = PrinterChoices()
        for setting in settings {
            guard let value = options[setting.keyword] else { continue }
            if setting.role.isTrack ? !value.isEmpty : setting.choices.contains(where: { $0.id == value }) { choices[setting.role] = value }
        }
        if mayPrintBothSides, let needed = match?.driver?.twoSided, needed.allSatisfy({ options[$0.key] == $0.value }) { choices.turnsCards = true }
        return choices
    }

    /// Whether a print of these sides has the printer turn each card over.
    private func turnsCards(for sides: [SideKind], with choices: PrinterChoices) -> Bool {
        printsBothSides(with: choices) && sides.contains(.front) && sides.contains(.back)
    }

    /// The front's clear coat that's the back's own, for a back printed by itself: the same choice where the driver has it for both, as
    /// a wide stripe and a narrow one leave the same thing bare, or one that leaves the same bare. Nil when there's none.
    func coatOfBackAlone(in choices: PrinterChoices) -> DriverChoice? {
        guard let back = choice(.backCoat, in: choices), let bare = back.bare.map(Set.init) else { return nil }
        let same = setting(.frontCoat)?.choices.filter { $0.bare.map(Set.init) == bare } ?? []
        return same.first { $0.id == back.id } ?? same.first { $0.title == back.title } ?? same.first
    }

    /// What the back is printed with, for a driver that asks about it apart from the front; nil for one that doesn't, or when it's
    /// color and the ribbon has none.
    func backColors(in choices: PrinterChoices) -> DriverChoice? {
        guard let back = choice(.backColors, in: choices) else { return nil }
        let front = choice(.ribbon, in: choices)?.front
        return front?.contains(.color) == false && back.back?.contains(.color) == true ? nil : back
    }
}

// MARK: - How cards are drawn

extension PrinterProfile {
    /// How cards are drawn for the printer with these choices; nil for a printer that isn't a known card printer.
    public func plan(for choices: PrinterChoices) -> CardPlan? { plan(for: choices, sides: SideKind.allCases) }

    /// The same for a print of some sides: a back printed by itself is the side the printer takes for the front, and gets the
    /// front's panels.
    public func plan(for choices: PrinterChoices, sides: [SideKind]) -> CardPlan? {
        guard isCardPrinter, let model = match?.model else { return nil }
        let both = turnsCards(for: sides, with: choices), ribbon = choice(.ribbon, in: choices), usual = model.method.usualPanels
        let front = ribbon?.front.map(Set.init) ?? usual
        let back = both ? (backColors(in: choices)?.back ?? ribbon?.back).map(Set.init) ?? usual : front
        let black = choice(.black, in: choices)?.black ?? .resinOverColor
        let frontGaps = choice(.frontCoat, in: choices)?.bare ?? []
        let backGaps = if both {
            choice(.backCoat, in: choices)?.bare ?? []
        } else if setting(.backCoat) == nil {
            frontGaps
        } else {
            // What the driver does by itself, when it has no such coat for the side it takes for the front.
            (coatOfBackAlone(in: choices) ?? choice(.frontCoat, in: PrinterChoices()))?.bare ?? []
        }

        /// A side's panels as these choices use them. Black in colors needs color panels, so a side without them still gets its resin.
        func used(_ panels: Set<Panel>, gaps: [CoatGap]) -> Set<Panel> {
            var panels = panels
            if black == .color, panels.contains(.color) { panels.remove(.resinBlack) }
            if gaps.contains(.everything) { panels.remove(.overlay) }
            return panels
        }
        return CardPlan(dotsPerInch: model.dotsPerInch, front: used(front, gaps: frontGaps), back: used(back, gaps: backGaps),
                        resin: usesMakersDriver ? match?.driver?.resin : nil, black: black, margin: model.margin, frontGaps: frontGaps, backGaps: backGaps,
                        shapes: match?.driver?.language?.shapes, ink: ribbon?.ink.flatMap(RGBAColor.init(hex:)))
    }
}

extension SettingRole {
    /// Whether it's a track of a magnetic stripe, whose value is the track's text rather than one of a list of choices.
    public var isTrack: Bool { self == .track1 || self == .track2 || self == .track3 }
}

private extension PrinterModel.Method {
    /// What such a printer puts on a card when its ribbon isn't known.
    var usualPanels: Set<Panel> {
        switch self {
        case .dyeSublimation: [.color, .resinBlack, .overlay]
        case .retransfer: [.color, .resinBlack]
        case .resin, .rewritable: [.resinBlack]
        case .inkjet: [.color]
        }
    }
}
