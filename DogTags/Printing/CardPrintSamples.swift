#if DEBUG
import AppKit
import DogTagsKit

/// Invented card printers for the print check and its pictures: the same maker's as Printer Doctor's, with more to choose.
enum CardPrintSamples {
    /// What sets one apart from the next.
    struct Traits {
        /// 2 when it turns cards over.
        var sides = 2
        var sidesVary = false
        /// Whether how its driver picks blacks is known, so pages go to it as pictures.
        var hasRule = true
        /// The tracks its driver takes.
        var tracks: [SettingRole] = []
        var dotsPerInch = 300.0
        var evidence = PrinterEvidence.driver
        /// Whether anything's known of how its driver prints two sides.
        var knowsSides = true
        /// Whether its clear coat can leave a wide stripe bare too, as well as the usual one.
        var hasWideStripe = false
    }

    static let modes = ["Partial", "Standard"]

    static func printer(_ queue: String = "Badger", _ change: (inout Traits) -> Void = { _ in }) -> CardPrinters.Printer {
        var traits = Traits()
        change(&traits)
        func coats(_ side: String) -> [DriverChoice] {
            [DriverChoice(id: "\(side)All", title: "Whole card", bare: []), DriverChoice(id: "\(side)NoStripe", title: "All but the magnetic stripe", bare: [.magneticStripe])]
                + (traits.hasWideStripe ? [DriverChoice(id: "\(side)NoWideStripe", title: "All but a wide magnetic stripe", bare: [.magneticStripe])] : [])
        }
        let settings = [
            // The dye black ribbon needs another option with it, and the others need it left alone.
            DriverSetting(role: .ribbon, keyword: "BadgeRibbon", choices: DoctorSamples.ribbons + [
                DriverChoice(id: "BO", title: "Photo black and clear coat (BO)", front: [.dyeBlack, .overlay], back: [.dyeBlack, .overlay], also: ["BadgeMode": "Standard"]),
            ]),
            DriverSetting(role: .black, keyword: "BadgeBlack", choices: [DriverChoice(id: "Over", title: "Resin over color", black: .resinOverColor),
                                                                         DriverChoice(id: "Only", title: "Resin only", black: .resinOnly),
                                                                         DriverChoice(id: "Color", title: "Color only", black: .color)]),
            DriverSetting(role: .frontCoat, keyword: "BadgeCoat", choices: coats("")),
            DriverSetting(role: .backCoat, keyword: "BadgeBackCoat", choices: coats("Back")),
            // One choice is nothing to choose.
            DriverSetting(role: .quality, keyword: "BadgeSpeed", choices: [DriverChoice(id: "Best", title: "Best")]),
        ] + traits.tracks.map { DriverSetting(role: $0, keyword: "Badge\($0.title.replacingOccurrences(of: " ", with: ""))") }
        let driver = DoctorSamples.driver {
            $0.settings = settings
            $0.resin = traits.hasRule ? ResinRule(threshold: 55) : nil
            $0.evidence = traits.evidence
            if !traits.knowsSides { ($0.oneSided, $0.twoSided) = ([:], [:]) }
        }
        let match = DoctorSamples.match(driver: driver) {
            ($0.sides, $0.sidesVary, $0.dotsPerInch, $0.evidence) = (traits.sides, traits.sidesVary, traits.dotsPerInch, traits.evidence)
        }
        var description = DoctorSamples.description()
        description.options = settings.filter { !$0.role.isTrack }.map { setting in
            .init(keyword: setting.keyword, title: "Badge \(setting.role.title)", defaultChoice: setting.choices[0].id, choices: setting.choices.map { .init(id: $0.id, title: "\($0.id) Choice") })
        } + [.init(keyword: "BadgeSides", title: "Sides", defaultChoice: "Front", choices: DoctorSamples.sides),
             .init(keyword: "BadgeMode", title: "Mode", defaultChoice: "Partial", choices: modes.map { .init(id: $0, title: $0) })]
        // A driver of its own accord offers a ribbon DogTags doesn't.
        description.options[0].choices.append(.init(id: "GOLD", title: "Gold Foil"))
        description.conflicts = [.init([.init(keyword: "BadgeRibbon", choice: "KO"), .init(keyword: "BadgeCoat", choice: "NoStripe")])]
        return CardPrinters.Printer(queue: queue, profile: .make(name: "Acme Badger 5", description: description, catalog: PrinterCatalog(makers: [match.maker])))
    }

    /// An inkjet with a tray for cards, known only from its maker's guide.
    static func inkjet() -> CardPrinters.Printer {
        let match = DoctorSamples.match(driver: nil) {
            ($0.name, $0.matches, $0.kind, $0.method, $0.sides, $0.evidence) = ("Inkwell 80", ["Inkwell 80"], .inkjetTray, .inkjet, 1, .guide)
            $0.notes = ["Cards print from the card tray, two at a time.", "Use cards with a coating for inkjets."]
        }
        return CardPrinters.Printer(queue: "Inkwell", profile: PrinterProfile(name: "Acme Inkwell 80", match: match))
    }

    /// The papers of an inkjet with a tray for cards that also prints to the edge.
    static let trayPapers = [
        CardPaperOption(id: "na-letter", title: "US Letter", size: CGSize(width: 612, height: 792), margins: 34),
        CardPaperOption(id: "na-letter.Fullbleed", title: "US Letter", size: CGSize(width: 612, height: 792), margins: 0),
        CardPaperOption(id: "photo-4x6.Fullbleed", title: "4 x 6 Borderless", size: CGSize(width: 288, height: 432), margins: 0),
        CardPaperOption(id: "tiny.Fullbleed", title: "Stamp Borderless", size: CGSize(width: 72, height: 72), margins: 0),
        CardPaperOption(id: "card", title: "PVC ID Card", size: CGSize(width: 153, height: 243), margins: 12),
        CardPaperOption(id: "card.Fullbleed", title: "PVC ID Card", size: CGSize(width: 153, height: 243), margins: 0),
    ]
    static let officePapers = [
        CardPaperOption(id: "na-letter", title: "US Letter", size: CGSize(width: 612, height: 792), margins: 34),
        CardPaperOption(id: "iso-a4", title: "A4", size: CGSize(width: 595, height: 842), margins: 34),
        CardPaperOption(id: "na-legal", title: "US Legal", size: CGSize(width: 612, height: 1008), margins: 34),
        CardPaperOption(id: "iso-a5", title: "A5", size: CGSize(width: 420, height: 595), margins: 34),
    ]

    /// The print check's badge with every person's name and number on its magnetic stripe, which has its place on the back. The
    /// fifth person's name has a letter no stripe can hold.
    static func striped(people: Int) -> BadgeDesign {
        var design = PrintBench.design(people: people)
        design.stripe = MagneticStripe(track1: "{Full Name}", track2: "{Number}")
        design.back?.zones = [Zone(kind: .magneticStripe)]
        return design
    }
}
#endif
