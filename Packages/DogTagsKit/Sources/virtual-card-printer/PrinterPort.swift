import Foundation

struct PortError: Error { var words: String }

/// A network port that takes connections, each on a thread of its own. Plain sockets, so it's certain that nothing but this Mac can
/// reach it unless it's meant to.
final class PrinterPort: Sendable {
    let number: UInt16
    private let socket: Int32

    init(_ number: UInt16, isOnNetwork: Bool) throws {
        self.number = number
        socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socket >= 0 else { throw Self.error(number) }
        var yes: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = number.bigEndian
        address.sin_addr.s_addr = (isOnNetwork ? INADDR_ANY : INADDR_LOOPBACK).bigEndian
        let isBound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
        guard isBound, listen(socket, 16) == 0 else {
            let error = Self.error(number)
            Darwin.close(socket)
            throw error
        }
    }

    private static func error(_ number: UInt16) -> PortError {
        switch errno {
        case EADDRINUSE: PortError(words: "Something else is using port \(number). Try another with --port.")
        case EACCES: PortError(words: "Port \(number) is kept for the system. Try one over 1024 with --port.")
        default: PortError(words: "Port \(number) couldn’t be opened: \(String(cString: strerror(errno))).")
        }
    }

    /// Takes connections for ever.
    func start(_ meet: @escaping @Sendable (Caller) -> Void) {
        let socket = socket
        Thread.detachNewThread {
            while true {
                let other = accept(socket, nil, nil)
                guard other >= 0 else {
                    // Out of files, most likely. It goes on when some are closed.
                    if errno != EINTR { usleep(200_000) }
                    continue
                }
                Thread.detachNewThread {
                    let caller = Caller(other)
                    meet(caller)
                    caller.hangUp()
                }
            }
        }
    }
}

/// Whoever is connected.
final class Caller: @unchecked Sendable {
    enum Heard { case some(Data), pause, end }

    private var socket: Int32
    init(_ socket: Int32) {
        self.socket = socket
        var yes: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        // One that never reads what it's told doesn't hold the printer up for ever.
        var patience = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Waits for more, or says that nothing has come for a tenth of a second.
    func hear(upTo most: Int = 1 << 16, pausesAfter milliseconds: Int32 = 100) -> Heard {
        var waiting = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
        let ready = poll(&waiting, 1, milliseconds)
        if ready == 0 || (ready < 0 && errno == EINTR) { return .pause }
        var bytes = [UInt8](repeating: 0, count: most)
        let count = recv(socket, &bytes, most, 0)
        if count < 0, errno == EINTR { return .pause }
        return count > 0 ? .some(Data(bytes[..<count])) : .end
    }

    /// Whether the other end is still connected. What it has sent stays where it is.
    var isThere: Bool {
        var waiting = pollfd(fd: socket, events: 0, revents: 0)
        return poll(&waiting, 1, 0) <= 0 || waiting.revents & Int16(POLLHUP | POLLERR | POLLNVAL) == 0
    }

    /// False once nobody's listening.
    @discardableResult
    func say(_ data: Data) -> Bool {
        var rest = data[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { send(socket, $0.baseAddress, $0.count, 0) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            rest = rest.dropFirst(count)
        }
        return true
    }

    func hangUp() {
        guard socket >= 0 else { return }
        close(socket)
        socket = -1
    }
}
