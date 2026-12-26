import Foundation
import Testing
@testable import DogTagsKit

/// Checks the makers' files in `Resources/Printers`. A failure names the file and says what to change.
struct PrinterFilesTests {
    @Test func everyFileCanBeRead() throws {
        let folder = try #require(PrinterCatalog.standardFolder, "The makers’ files aren’t in the package’s resources.")
        let (makers, mistakes) = PrinterCatalog.read(folder: folder)
        #expect(mistakes.map(\.description) == [])
        #expect(!makers.isEmpty)
        #expect(PrinterCatalog.standard.makers == makers)
    }

    @Test func everyFileMakesSense() {
        let mistakes = PrinterFileCheck.mistakes(in: PrinterCatalog.standard)
        #expect(mistakes == [])
    }

    @Test func everyMatchFindsItsOwnModel() {
        let mistakes = PrinterFileCheck.mistakenMatches(in: PrinterCatalog.standard)
        #expect(mistakes == [])
    }

    /// The checks themselves catch what they're for.
    @Test func theChecksFindMistakes() {
        let ribbon = DriverSetting(role: .ribbon, keyword: "Ribbon", choices: [
            DriverChoice(id: "K", title: "Black"), DriverChoice(id: "K", title: "Black again", front: [.resinBlack], also: ["Speed": "Fast"]),
        ])
        let back = DriverSetting(role: .backColors, keyword: "Back", choices: [DriverChoice(id: "K", title: "Black")])
        let quality = DriverSetting(role: .quality, keyword: "Speed", choices: [])
        let driver = PrinterDriver(id: "d", name: "Driver", minimumSystem: "15", maximumSystem: "13.1", settings: [ribbon, ribbon, back, quality], oneSided: ["Speed": "Slow"],
                                   notes: ["Good.", "Slow. Very slow."])
        let maker = PrinterMaker(id: "acme", name: "Acme", matches: ["Acme"], drivers: [driver, driver], models: [
            PrinterModel(id: "a1", name: "A1", matches: ["A1"], cards: ["cr80", "cr99"], driver: "e"),
            PrinterModel(id: "a2", name: "A2", matches: ["A1", "300"], kind: .inkjetTray),
        ])
        let catalog = PrinterCatalog(makers: [maker])
        #expect(PrinterFileCheck.mistakes(in: catalog) == [
            "acme.json: the driver id “d” is used twice",
            "acme.json, d: the setting “ribbon” is there twice",
            "acme.json, d: the option “Ribbon” is used by two settings",
            "acme.json, d, ribbon: the choice “K” is there twice",
            "acme.json, d, ribbon, K: a ribbon has to say what panels it prints on the front",
            "acme.json, d, ribbon, K: “also” sets “Speed”, which the setting “quality” is for",
            "acme.json, d, backColors, K: has to say what panels it prints on the back",
            "acme.json, d, quality: has no choices",
            "acme.json, d: “oneSided” sets “Speed”, which the setting “quality” is for",
            "acme.json, d: the note “Slow. Very slow.” should be one short sentence",
            "acme.json, d: the oldest macOS is newer than the newest",
            "acme.json, a1: “e” isn’t one of the file’s drivers",
            "acme.json, a1: “cr99” isn’t a card size DogTags knows",
            "acme.json, a2: an inkjet with a tray for cards has the method “inkjet”",
            "acme.json, a2: the match “300” is only a number, which could be anything: write the maker’s name with it",
        ])
        #expect(PrinterFileCheck.mistakenMatches(in: catalog) == ["acme.json, a2: “A1” finds acme/a1"])
    }

    /// DogTags' own drivers are checked like the makers'. A dialect with a mistake in it matters most: the usual one is spoken instead, and a
    /// printer that's sent the wrong language can print nonsense.
    @Test func theChecksFindMistakesInOurOwnDrivers() {
        let own = PrinterDriver(id: "own", name: "DogTags", settings: [DriverSetting(role: .ribbon, keyword: "ribbon", choices: [DriverChoice(id: "k", title: "Black")])], language: .magicard)
        let evolis = PrinterDriver(id: "other", name: "DogTags", language: .evolis)
        func model(_ id: String, _ driver: String, _ dialect: String?) -> PrinterModel {
            PrinterModel(id: id, name: id, matches: [id], direct: DirectSupport(driver: driver, dialect: dialect))
        }
        let maker = PrinterMaker(id: "acme", name: "Acme", matches: ["Acme"], models: [
            model("b1", "own", nil), model("b2", "own", "360"), model("b3", "own", "Rio Pro"), model("b4", "other", "tattoo"), model("b5", "other", "360"),
        ], direct: [own, evolis, evolis])
        #expect(PrinterFileCheck.mistakes(in: PrinterCatalog(makers: [maker])) == [
            "acme.json: the driver id “other” is used twice",
            "acme.json, own, ribbon, k: a ribbon has to say what panels it prints on the front",
            "acme.json, b3: DogTags doesn’t know the dialect “Rio Pro”",
            "acme.json, b5: DogTags doesn’t know the dialect “360”",
        ])
    }
}

/// What can be wrong with makers' files that can be read.
enum PrinterFileCheck {
    static func mistakes(in catalog: PrinterCatalog) -> [String] {
        repeated(catalog.makers.map(\.id)).map { "the maker id “\($0)” is used twice" } + catalog.makers.flatMap(mistakes)
    }

    /// Matches that don't find the model they're listed for, among every maker's printers.
    static func mistakenMatches(in catalog: PrinterCatalog) -> [String] {
        catalog.makers.flatMap { maker in
            maker.models.flatMap { model in
                model.matches.compactMap { name in
                    let found = catalog.match(PrinterIdentity(manufacturer: model.brand ?? maker.matches[0], model: name))
                    if found?.maker.id == maker.id, found?.model?.id == model.id { return nil }
                    return "\(maker.id).json, \(model.id): “\(name)” finds \(found.map { "\($0.maker.id)/\($0.model?.id ?? "no model")" } ?? "nothing")"
                }
            }
        }
    }

    private static func mistakes(in maker: PrinterMaker) -> [String] {
        let file = "\(maker.id).json", drivers = Set(maker.drivers.map(\.id)), cards = Set(CardStock.standard.map(\.id))
        var found = repeated(maker.drivers.map(\.id)).map { "\(file): the driver id “\($0)” is used twice" }
        found += repeated(maker.direct.map(\.id)).map { "\(file): the driver id “\($0)” is used twice" }
        found += repeated(maker.models.map(\.id)).map { "\(file): the model id “\($0)” is used twice" }
        for drivers in [maker.drivers, maker.direct] {
            var seen: Set<String> = []
            for driver in drivers where seen.insert(driver.id).inserted { found += mistakes(in: driver, "\(file), \(driver.id)") }
        }
        for model in maker.models {
            let place = "\(file), \(model.id)"
            if let driver = model.driver, !drivers.contains(driver) { found.append("\(place): “\(driver)” isn’t one of the file’s drivers") }
            if let use = model.direct, let dialect = use.dialect, let language = maker.direct.first(where: { $0.id == use.driver })?.language, !dialects(of: language).contains(dialect) {
                found.append("\(place): DogTags doesn’t know the dialect “\(dialect)”")
            }
            found += model.cards.filter { !cards.contains($0) }.map { "\(place): “\($0)” isn’t a card size DogTags knows" }
            if model.kind == .inkjetTray, model.method != .inkjet {
                found.append("\(place): an inkjet with a tray for cards has the method “inkjet”")
            }
            found += model.matches.filter { name in !NameWords(name).words.contains { $0.contains(where: \.isLetter) } }.map {
                "\(place): the match “\($0)” is only a number, which could be anything: write the maker’s name with it"
            }
            found += model.notes.filter { !isHeading($0) }.map { "\(place): the note “\($0)” should be one short sentence" }
        }
        return found
    }

    private static func mistakes(in driver: PrinterDriver, _ place: String) -> [String] {
        var found = repeated(driver.settings.map(\.role.rawValue)).map { "\(place): the setting “\($0)” is there twice" }
        found += repeated(driver.settings.map(\.keyword)).map { "\(place): the option “\($0)” is used by two settings" }
        let roles = Dictionary(driver.settings.map { ($0.keyword, $0.role) }) { first, _ in first }
        func taken(_ options: [String: String], by who: String) -> [String] {
            options.keys.sorted().compactMap { keyword in roles[keyword].map { "\(who) sets “\(keyword)”, which the setting “\($0.rawValue)” is for" } }
        }
        var seen: Set<SettingRole> = []
        for setting in driver.settings where seen.insert(setting.role).inserted {
            let here = "\(place), \(setting.role.rawValue)"
            if setting.role.isTrack {
                if !setting.choices.isEmpty { found.append("\(here): a track’s value is its text, so it has no choices") }
                continue
            }
            if setting.choices.isEmpty { found.append("\(here): has no choices") }
            found += repeated(setting.choices.map(\.id)).map { "\(here): the choice “\($0)” is there twice" }
            for choice in setting.choices {
                switch setting.role {
                case .ribbon where choice.front?.isEmpty != false: found.append("\(here), \(choice.id): a ribbon has to say what panels it prints on the front")
                case .backColors where choice.back?.isEmpty != false: found.append("\(here), \(choice.id): has to say what panels it prints on the back")
                case .black where choice.black == nil: found.append("\(here), \(choice.id): has to say what it does with “black”")
                case .frontCoat where choice.bare == nil, .backCoat where choice.bare == nil: found.append("\(here), \(choice.id): has to say what it leaves “bare”")
                default: break
                }
                found += taken(choice.also ?? [:], by: "\(here), \(choice.id): “also”")
            }
        }
        found += taken(driver.oneSided, by: "\(place): “oneSided”") + taken(driver.twoSided, by: "\(place): “twoSided”")
        found += driver.notes.filter { !isHeading($0) }.map { "\(place): the note “\($0)” should be one short sentence" }
        if let oldest = driver.minimumSystem, let newest = driver.maximumSystem, oldest.compare(newest, options: .numeric) == .orderedDescending {
            found.append("\(place): the oldest macOS is newer than the newest")
        }
        return found
    }

    /// The words `PRINTERS.md` gives for each language.
    private static func dialects(of language: DirectLanguage) -> Set<String> {
        switch language {
        case .magicard: ["rio-pro", "360"]
        case .evolis: ["tattoo", "dualys"]
        }
    }

    /// Notes are shown one by one, as headings.
    private static func isHeading(_ note: String) -> Bool { note.count <= 110 && note.hasSuffix(".") && !note.contains(". ") }

    private static func repeated(_ names: [String]) -> [String] {
        var seen: Set<String> = [], twice: [String] = []
        for name in names where !seen.insert(name).inserted && !twice.contains(name) { twice.append(name) }
        return twice
    }
}
