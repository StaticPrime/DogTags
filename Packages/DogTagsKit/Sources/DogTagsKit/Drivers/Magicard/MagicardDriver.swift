import CoreGraphics
import Foundation

/// Speaks to Magicard printers. PLACEHOLDER (magicard worker)
struct MagicardDriver: DirectDriver {
    let model: PrinterModel
    let use: DirectSupport
    let profile: PrinterProfile

    func raster(for card: CGSize) throws -> CardRaster { throw DirectError.cardSize }
    func job(for card: DirectCard, choices: PrinterChoices) throws -> Data { throw DirectError.nothingToPrint }
    var questions: [Data] { [] }
    func isWhole(_ answer: Data) -> Bool { false }
    func status(from answers: [Data?]) -> DirectStatus { DirectStatus() }
    func takingCard(to station: ChipStation) -> Data? { nil }
    var ejecting: Data? { nil }
}

/// Reads Magicard jobs back. PLACEHOLDER (magicard worker)
enum MagicardJobReader {
    static func read(_ data: Data) -> (job: JobReading, length: Int)? { nil }
}
