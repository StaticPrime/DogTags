import DogTagsKit
import Foundation

/// What DogTags' own drivers print that no maker's driver can be told about: layers for a special panel, as they're drawn.
nonisolated enum DirectPanels {
    /// The makers with a printer that takes such layers from Print Directly.
    static func makers(for channel: PrintChannel) -> [String] { Panel(channel).flatMap { known[$0] } ?? [] }

    private static let known = makers(in: .standard)

    static func makers(in catalog: PrinterCatalog) -> [Panel: [String]] {
        var makers: [Panel: [String]] = [:]
        for kind in catalog.direct {
            let shaped = kind.models.reduce(into: Set<Panel>()) { found, model in
                found.formUnion(PrinterProfile.direct(model, of: kind.maker)?.match?.driver?.language?.shapes ?? [])
            }
            for panel in shaped { makers[panel, default: []].append(kind.maker.name) }
        }
        return makers
    }

    /// Which printers do, in a sentence: "Print Directly can, on Evolis printers when the ribbon has a clear coat." Nil when none does.
    static func sentence(for channel: PrintChannel, among makers: [String]) -> String? {
        guard !makers.isEmpty else { return nil }
        let names = makers.formatted(.list(type: .or).locale(Locale(identifier: "en_US")))
        let ribbon = switch channel {
        case .overlayMask: "a clear coat"
        case .uv: "a UV panel"
        case .metallic: "a metallic panel"
        case .color, .resinBlack, .previewOnly: "the panel"
        }
        return "Print Directly can, on \(names) printers when the ribbon has \(ribbon)."
    }
}
