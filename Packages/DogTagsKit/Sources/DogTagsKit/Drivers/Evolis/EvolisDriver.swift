import CoreGraphics
import Foundation

/// Speaks to Evolis printers. PLACEHOLDER (evolis worker)
struct EvolisDriver: DirectDriver {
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

/// Reads Evolis jobs back. PLACEHOLDER (evolis worker)
enum EvolisJobReader {
    static func read(_ data: Data) -> (job: JobReading, length: Int)? { nil }
}
