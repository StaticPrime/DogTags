import DogTagsKit
import Foundation
import Network

/// Opens the way to a printer. The parts that touch one are put in by whoever makes it, so checks put in their own.
struct PrinterOpening {
    /// Takes over a printer that's plugged in. It may wait, so it isn't called on the main thread.
    var plug: @Sendable (_ device: UInt64, _ name: String) throws -> any USBPipes = { try IOKitPipes(device: $0, name: $1) }
    /// The queues as they are now.
    var queues: QueueFinder.Look = QueueFinder.registry
    /// Hands a file to a queue.
    var submit: QueueConnection.Submit = QueueConnection.print
    /// How many cards a queue still has.
    var waiting: QueueConnection.Waiting = QueueConnection.waiting
    /// How long to wait for a printer on the network to pick up.
    var patience: Duration = .seconds(10)

    func open(_ printer: DirectPrinter) async throws -> any DirectConnection {
        let name = printer.name, patience = patience
        switch printer.way {
        case let .usb(device):
            let plug = plug
            return try await Self.connection { try await Self.wire(to: device, name: name, plug: plug) }
        case let .address(host, port):
            guard let port = NWEndpoint.Port(rawValue: port) else { throw DirectError.notReached("That address can’t be right: a port is a number from 1 to 65535.") }
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: port)
            return try await Self.connection { try await NetworkWire.open(to: endpoint, name: name, patience: patience) }
        case let .announced(service, type, domain):
            let endpoint = NWEndpoint.service(name: service, type: type, domain: domain, interface: nil)
            return try await Self.connection { try await NetworkWire.open(to: endpoint, name: name, patience: patience) }
        case let .queue(queue):
            let report = await queues().first { $0.report.queue == queue }?.report
            try Task.checkCancellation()
            try Self.check(report, name: name)
            return QueueConnection(queue: queue, submit: submit, waiting: waiting)
        }
    }

    /// A connection that finds its way to the printer again when the printer hangs up between two cards, as some do.
    private static func connection(_ reach: @escaping @Sendable () async throws -> any PrinterWire) async throws -> any DirectConnection {
        await WiredConnection.over(try await reach(), again: reach)
    }

    private nonisolated static func wire(to device: UInt64, name: String, plug: @escaping @Sendable (UInt64, String) throws -> any USBPipes) async throws -> any PrinterWire {
        let pipes = try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result { try plug(device, name) }) }
        }
        let wire = USBWire(pipes)
        // Nobody's waiting for it any more, so it goes back at once.
        if Task.isCancelled {
            await wire.letGo()
            throw CancellationError()
        }
        return wire
    }

    /// Whether a queue sends on what it's given now. One that doesn't would keep the cards, and print them some other day.
    nonisolated static func check(_ report: PrinterReport?, name: String) throws {
        guard let report else { throw DirectError.notReached("macOS doesn’t have a queue for \(name) any more.") }
        if report.isPaused { throw DirectError.notReached("\(name) is paused in macOS, so cards would wait in its queue. Resume it in System Settings ▸ Printers & Scanners, then try again.") }
        if report.isConnected == false { throw DirectError.notReached("macOS can’t reach \(name). Check that it’s on and connected, then try again.") }
    }
}
