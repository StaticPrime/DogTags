import Foundation
import Testing
@testable import DogTagsKit

/// What the catalog says of DogTags' own Evolis driver: only what the driver can do, and no more than is known.
struct EvolisCatalogTests {
    typealias P = EvolisProbe

    /// The guide's words for the ribbons there are, less the ones that aren't offered.
    private static let ribbons: Set<String> = ["ymcko", "ymckok", "ko", "k", "kb", "Ka", "kw", "kr", "kbl", "kgr", "kgo", "ksi", "ksc"]

    @Test func whichPrintersHaveIt() {
        #expect(P.models.map(\.id) == ["tattoo", "new-pebble", "dualys", "dualys-3", "quantum", "kiosk"])
        #expect(P.maker.models.filter { $0.method != .dyeSublimation }.allSatisfy { $0.direct == nil })
        for model in P.models {
            #expect(P.maker.direct.contains { $0.id == model.direct?.driver } && P.profile(model.id).directDriver is EvolisDriver, "\(model.id)")
            // Nobody has printed a card with it.
            #expect(model.direct?.evidence != .printed && model.evidence != .printed && model.cards == ["cr80"] && model.dotsPerInch == 300, "\(model.id)")
        }
        #expect(P.maker.direct.allSatisfy { $0.language == .evolis && $0.evidence != .printed })
    }

    /// The same checks as for makers' drivers.
    @Test func itsSettingsMakeSense() {
        var maker = P.maker
        maker.drivers = maker.direct
        for index in maker.models.indices { maker.models[index].driver = maker.models[index].direct?.driver }
        #expect(PrinterFileCheck.mistakes(in: PrinterCatalog(makers: [maker])) == [])
    }

    @Test func everyChoiceIsOneItCanMake() throws {
        for driver in P.maker.direct {
            for setting in driver.settings {
                #expect([.ribbon, .black, .frontCoat, .backCoat].contains(setting.role), "\(driver.id)")
                #expect(Set(setting.choices.map(\.title)).count == setting.choices.count, "\(driver.id)")
            }
            for ribbon in driver.settings.first(where: { $0.role == .ribbon })?.choices ?? [] {
                #expect(Self.ribbons.contains(ribbon.id), "\(ribbon.id)")
                // The panels are in its name.
                let name = ribbon.id.lowercased(), black: Set<Panel> = name == "ko" ? [.resinBlack, .overlay] : [.resinBlack]
                let front: Set<Panel> = name.hasPrefix("ymc") ? [.color, .resinBlack, .overlay] : black
                #expect(ribbon.front.map(Set.init) == front && ribbon.back.map(Set.init) == (name == "ymckok" ? [.resinBlack] : front), "\(ribbon.id)")
            }
        }
    }

    /// The names these printers give themselves find the right one, and newer printers aren't taken for them, nor is one that rewrites cards
    /// and has no ribbon.
    @Test func namesFindTheRightPrinter() {
        for (name, id) in [("Dualys 3", "dualys-3"), ("Dualys", "dualys"), ("Pebble", "new-pebble"), ("New Pebble", "new-pebble"), ("Tattoo", "tattoo"),
                           ("Tattoo RW 2", "tattoo-rw-2"), ("Tattoo RW", "tattoo-rw-2"), ("Quantum", "quantum"), ("Quantum2", "quantum2"), ("Kiosk", "kiosk"),
                           ("Primacy", "primacy"), ("Zenius", "zenius"), ("Pebble 4", "pebble-4"), ("Pebble4", "pebble-4"), ("Tattoo 2", "tattoo-2"),
                           ("Tattoo2", "tattoo-2")] {
            #expect(PrinterCatalog.standard.match(PrinterIdentity(manufacturer: "Evolis", model: "Evolis \(name)"))?.model?.id == id, "\(name)")
        }
        // The guide came before these two, so they don't get its commands.
        #expect(PrinterCatalog.standard.makers.flatMap(\.models).filter { ["pebble-4", "tattoo-2"].contains($0.id) }.map { $0.direct == nil } == [true, true])
    }
}
