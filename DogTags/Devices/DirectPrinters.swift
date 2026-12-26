import DogTagsKit
import Foundation
import Observation

/// A card printer DogTags can print to by itself, and the way to it.
struct DirectPrinter: Identifiable, Hashable, Sendable {
    enum Way: Hashable, Sendable {
        /// Plugged in, by its place in the Mac's list of devices.
        case usb(UInt64)
        /// On the network, as somebody typed it.
        case address(String, port: UInt16)
        /// On the network, as it announced itself.
        case announced(name: String, type: String, domain: String)
        /// Through a queue the Mac already has for it, whose own driver is passed by. The printer can't answer this way.
        case queue(String)
    }

    /// The same each time the printer's found the same way.
    var id: String
    var name: String
    var profile: PrinterProfile
    var way: Way
}

/// The card printers DogTags can print to by itself: the ones plugged in, the ones on the network, and the ones with a queue.
///
/// Nothing is looked for until `look()`, and the network only when `looksOnNetwork`: macOS asks the person about that the first time.
/// PLACEHOLDER (connections worker)
@Observable
final class DirectPrinters {
    static let shared = DirectPrinters()

    private(set) var printers: [DirectPrinter] = []
    private(set) var isLooking = false
    /// Whether printers on the network are looked for too. Remembered; false to begin with.
    var looksOnNetwork = false

    /// Starts keeping `printers` up to date, until `stop()` has been called as many times.
    func look() {}
    func stop() {}

    /// Adds a printer by its network address ("192.168.1.40", "printer.local:9100"), for a model from the catalog. Remembered.
    func add(address: String, model: PrinterModel, of maker: PrinterMaker) throws -> DirectPrinter { throw DirectError.notReached("") }
    func remove(_ printer: DirectPrinter) {}

    /// Opens the way to a printer. Throws `DirectError.notReached` with what to do in plain words.
    func connect(to printer: DirectPrinter) async throws -> any DirectConnection { throw DirectError.notReached("") }

    #if DEBUG
    /// What checks print to in place of any real printer. While it's set, nothing is looked for or opened.
    static var standIn: (printers: [DirectPrinter], connect: (DirectPrinter) async throws -> any DirectConnection)?
    #endif
}
