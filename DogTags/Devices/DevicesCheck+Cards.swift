#if DEBUG
import CryptoKit
import DogTagsKit
import Foundation

/// Whole cards: drawn for each kind of printer, put in its language, and sent the way Print Directly sends them, to virtual printers that
/// save what they'd print. The app can't look at those pictures from its sandbox. So it reads each job itself, holds that against what was
/// drawn, and prints a line with the sum of each picture there should be, which `Tools/check-devices.sh` holds against the ones there are.
extension DevicesCheck {
    /// The printers for cards, by how far the port of each is from the first: past the ones for each kind of trouble. The Evolis is slow.
    private enum CardPort: UInt16 {
        case magicard = 7, evolis

        var folder: String { self == .magicard ? "magicard" : "evolis" }
    }

    /// A printer that was added by its address, and what drives it.
    private struct Reached {
        var way: any DirectConnection
        var profile: PrinterProfile
        var driver: any DirectDriver
        var port: CardPort

        func status() async throws -> DirectStatus {
            var answers: [Data?] = []
            for question in driver.questions { answers.append(try await way.ask(question, within: .seconds(30), until: driver.isWhole)) }
            return driver.status(from: answers)
        }
    }

    private static func reach(_ model: String, _ port: CardPort, from first: UInt16) async throws -> Reached {
        let printers = DirectPrinters(store: nil, usb: nil, network: nil, queues: nil)
        guard let maker = PrinterCatalog.standard.makers.first(where: { $0.models.contains { $0.id == model } }), let model = maker.models.first(where: { $0.id == model }) else {
            throw DirectError.notReached("no \(model)")
        }
        let printer = try printers.add(address: "127.0.0.1:\(first + port.rawValue)", model: model, of: maker)
        guard let driver = printer.profile.directDriver else { throw DirectError.notReached("no driver") }
        return Reached(way: try await printers.connect(to: printer), profile: printer.profile, driver: driver, port: port)
    }

    /// The sample badge as a job, drawn and read back. `number` is which job it is to its printer; nil for one that won't arrive.
    private static func job(_ number: Int?, for printer: Reached, sides: [SideKind], choices: PrinterChoices, stripe: MagneticStripe?, setup: [String: String] = [:]) throws -> Data {
        let design = SampleDesign.make(), raster = try printer.driver.raster(for: design.size), plan = printer.profile.plan(for: choices, sides: sides) ?? CardPlan()
        var drawn: [SideKind: CardPanels] = [:]
        for side in sides { drawn[side] = CardComposer.panels(side, of: design, assets: AssetStore(), plan: plan, raster: raster) }
        let job = try printer.driver.job(for: DirectCard(front: drawn[.front], back: drawn[.back], stripe: stripe, setup: setup), choices: choices)
        guard let number else { return job }

        let name = "\(printer.profile.match?.model?.name ?? "") job \(number)", language: DirectLanguage = printer.port == .magicard ? .magicard : .evolis
        guard let (read, length) = JobReading.read(job, as: language) else {
            check("\(name) can be read", false)
            return job
        }
        check("\(name) is whole", read.problems.isEmpty && read.sides.map(\.side) == sides && job[(job.startIndex + length)...].allSatisfy { $0 == 0 }, "\(read.problems) \(read.sides.count) \(length) of \(job.count)")
        for side in read.sides {
            let sent = [side.yellow, side.magenta, side.cyan, side.resinBlack].map { $0 == nil ? "none" : $0?.isEmpty == true ? "bare" : "ink" }.joined(separator: " ")
            check("\(name) prints its \(side.side) as it was drawn", drawn[side.side].map { isSame(side, as: $0) } ?? false, sent)
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DevicesCheck-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for picture in try read.savePictures(in: folder, job: number) {
            let sum = SHA256.hash(data: try Data(contentsOf: picture)).map { String(format: "%02x", $0) }.joined()
            print("DTDevicesCheck: picture \(sum) \(printer.port.folder)/\(picture.lastPathComponent)")
        }
        return job
    }

    /// Black to the dot, and each dye to the shades the printer has. Where there's black, the dyes under it are the driver's business.
    private static func isSame(_ side: JobReading.Side, as drawn: CardPanels) -> Bool {
        guard let dyes = PanelDots.dyes(of: drawn.color) else { return false }
        let black = drawn.others[.resinBlack].flatMap(PanelDots.init)
        // A panel with nothing on it needn't be sent.
        guard side.resinBlack == black || (side.resinBlack?.isEmpty ?? true) && (black?.isEmpty ?? true) else { return false }
        return zip([dyes.yellow, dyes.magenta, dyes.cyan], [side.yellow, side.magenta, side.cyan]).allSatisfy { drawn, read in
            guard let read else { return drawn.isEmpty }
            guard read.width == drawn.width, read.values.count == drawn.values.count else { return false }
            return drawn.values.withUnsafeBufferPointer { drawn in
                read.values.withUnsafeBufferPointer { read in
                    drawn.indices.allSatisfy { abs(Int(drawn[$0]) - Int(read[$0])) <= 4 || black?.values[$0] ?? 0 != 0 }
                }
            }
        }
    }

    static func checkCards(_ port: UInt16) async {
        do {
            let stripe = MagneticStripe(track1: "SILVA/ANA", track2: "12345"), both = PrinterChoices([.ribbon: "ymcko", .backColors: "color"], turnsCards: true)

            // A Magicard of the kind that answers, and one that isn't asked, so nothing's waited for.
            let enduro = try await reach("enduro", .magicard, from: port), status = try await enduro.status()
            check("a Magicard says how it is", status.state == .ready && status.cardsLeft == 200, "\(status.state)")
            try await enduro.way.send(job(1, for: enduro, sides: [.front, .back], choices: both, stripe: stripe, setup: status.setup), sent: nil)
            await enduro.way.close()
            let quiet = try await reach("magicard-600", .magicard, from: port)
            let unasked = await DevicesCheckSupport.outcome { check("(it says nothing)", try await quiet.way.status(with: quiet.driver) == DirectStatus()) }
            check("one that isn't asked isn't waited for", quiet.driver.questions.isEmpty && unasked.error == nil && unasked.seconds < 1 * DevicesCheckSupport.slack, "\(unasked)")
            try await quiet.way.send(job(2, for: quiet, sides: [.front], choices: PrinterChoices(), stripe: nil), sent: nil)
            await quiet.way.close()

            // An Evolis that takes its time: a card with two sides, one that's stopped halfway, and one more.
            let first = try await reach("dualys", .evolis, from: port)
            check("an Evolis says how it is", try await first.status().state == .ready)
            try await first.way.send(job(1, for: first, sides: [.front, .back], choices: both, stripe: stripe), sent: nil)
            let second = try job(nil, for: first, sides: [.front], choices: both, stripe: MagneticStripe(track3: "7")), gone = Locked(0), way = first.way
            let sending = Task {
                await DevicesCheckSupport.outcome {
                    try await way.send(second) { count in
                        gone.withLock { $0 = count }
                        if count >= second.count / 2 { withUnsafeCurrentTask { $0?.cancel() } }
                    }
                }
            }
            let stopped = await sending.value
            check("a card is stopped partway", stopped.error is CancellationError && gone.withLock { $0 < second.count * 3 / 4 }, "\(stopped) \(gone.withLock { $0 })")
            check("and nothing goes after it on that connection", await DevicesCheckSupport.outcome { try await way.send(second, sent: nil) }.error as? DirectError == .cutOff)
            await way.close()
            let third = try await reach("dualys", .evolis, from: port)
            check("(it's reached again)", try await third.status().state == .ready)
            try await third.way.send(job(2, for: third, sides: [.front], choices: both, stripe: MagneticStripe(track2: "8")), sent: nil)
            await third.way.close()
        } catch {
            check("cards are sent", false, "\(error)")
        }
    }
}
#endif
