import CoreGraphics
import Foundation

public enum Orientation: String, Codable, CaseIterable, Sendable {
    /// Wider than tall.
    case landscape
    /// Taller than wide.
    case portrait

    public var title: String { self == .landscape ? "Landscape" : "Portrait" }
}

/// The card (or badge) a design prints on: its size with the long edge across, and how round its corners are.
public struct CardStock: Hashable, Identifiable, Sendable {
    /// "cr80"; "custom" for a size someone typed in.
    public var id: String
    public var name: String
    /// The long edge, in millimeters.
    public var width: Double
    /// The short edge, in millimeters.
    public var height: Double
    /// In millimeters; 0 for square corners.
    public var cornerRadius: Double

    public init(id: String, name: String, width: Double, height: Double, cornerRadius: Double) {
        self.id = id
        self.name = name
        self.width = max(width, height)
        self.height = min(width, height)
        self.cornerRadius = cornerRadius
    }

    /// The card's size as it's designed, in millimeters.
    public func size(in orientation: Orientation) -> CGSize {
        orientation == .landscape ? CGSize(width: width, height: height) : CGSize(width: height, height: width)
    }

    /// The standard ID card (ISO/IEC 7810 ID-1): bank cards, ID badges, every card printer.
    public static let cr80 = CardStock(id: "cr80", name: "CR80 (Standard ID Card)", width: 85.6, height: 53.98, cornerRadius: 3.18)
    /// A little smaller than CR80, for adhesive-backed cards.
    public static let cr79 = CardStock(id: "cr79", name: "CR79 (Adhesive Back)", width: 83.9, height: 52.1, cornerRadius: 3.18)
    public static let cr100 = CardStock(id: "cr100", name: "CR100 (Oversized)", width: 98.5, height: 67, cornerRadius: 3.18)
    public static let cr50 = CardStock(id: "cr50", name: "CR50 (Key Tag Strip)", width: 88.9, height: 44.5, cornerRadius: 3.18)
    public static let id2 = CardStock(id: "id2", name: "ID-2 (A7)", width: 105, height: 74, cornerRadius: 3.18)
    public static let id3 = CardStock(id: "id3", name: "ID-3 (125 × 88 mm)", width: 125, height: 88, cornerRadius: 3.18)
    /// Event and conference badges, printed on sheets or paper badge stock.
    public static let eventBadge = CardStock(id: "badge4x3", name: "Event Badge (4 × 3 in)", width: 101.6, height: 76.2, cornerRadius: 0)
    public static let largeEventBadge = CardStock(id: "badge4x6", name: "Large Event Badge (4 × 6 in)", width: 152.4, height: 101.6, cornerRadius: 0)

    /// The stocks offered by name, most used first.
    public static let standard: [CardStock] = [.cr80, .cr79, .cr100, .cr50, .id2, .id3, .eventBadge, .largeEventBadge]

    /// A size someone typed in.
    public static func custom(width: Double, height: Double, cornerRadius: Double = 0) -> CardStock {
        CardStock(id: "custom", name: "Custom", width: width, height: height, cornerRadius: cornerRadius)
    }

    public static func standard(id: String) -> CardStock? { standard.first { $0.id == id } }

    public var isCustom: Bool { id == "custom" }
}

extension CardStock: Codable {
    private enum CodingKeys: String, CodingKey { case id, name, width, height, cornerRadius }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = container.decode(.id, or: "cr80")
        let standard = CardStock.standard(id: id), known = standard ?? .cr80
        // A standard stock goes by the name this version gives it, so one that's been renamed shows its new name.
        self.init(id: id, name: standard?.name ?? container.decode(.name, or: known.name),
                  width: max(container.decode(.width, in: DecodingLimits.length, or: known.width), 1),
                  height: max(container.decode(.height, in: DecodingLimits.length, or: known.height), 1),
                  cornerRadius: container.decode(.cornerRadius, in: DecodingLimits.length, or: known.cornerRadius))
    }
}
