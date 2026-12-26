// Lets a check of DogTags be its own printer. The app's sandbox may reach this Mac's ports, but not open any. So this opens two, which
// nothing outside this Mac can reach, and joins whoever connects to the first with whoever connects to the second: the app prints to the
// first, over a real connection, and the check plays the printer at the other end.
//
//   printer-relay <port>    Joins <port> and the one after it, one pair after another, until it's stopped.

import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)

func fail(_ words: String) -> Never {
    FileHandle.standardError.write(Data("printer-relay: \(words)\n".utf8))
    exit(1)
}

/// No more than this waits here: a printer that takes nothing is felt at the other end.
var room: Int32 = 1 << 15

func open(_ port: UInt16) -> Int32 {
    let listener = socket(AF_INET, SOCK_STREAM, 0)
    var yes: Int32 = 1, address = sockaddr_in()
    setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
    // Whoever connects gets what the listener has.
    setsockopt(listener, SOL_SOCKET, SO_RCVBUF, &room, socklen_t(MemoryLayout<Int32>.size))
    setsockopt(listener, SOL_SOCKET, SO_SNDBUF, &room, socklen_t(MemoryLayout<Int32>.size))
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
    let isBound = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
    }
    guard isBound, listen(listener, 16) == 0 else { fail("port \(port) can't be opened: \(String(cString: strerror(errno)))") }
    return listener
}

func next(_ listener: Int32) -> Int32 {
    while true {
        let caller = accept(listener, nil, nil)
        if caller >= 0 { return caller }
        if errno != EINTR { usleep(100_000) }
    }
}

/// Passes on what one says to the other, until it hangs up or the other can't be told any more.
func pass(from one: Int32, to other: Int32) {
    var bytes = [UInt8](repeating: 0, count: 1 << 14)
    while true {
        let count = recv(one, &bytes, bytes.count, 0)
        if count < 0, errno == EINTR { continue }
        guard count > 0 else { break }
        var start = 0
        while start < count {
            let sent = bytes.withUnsafeBytes { send(other, $0.baseAddress! + start, count - start, 0) }
            if sent < 0, errno == EINTR { continue }
            guard sent > 0 else {
                // Nobody's there. Whoever is still talking finds out too.
                shutdown(one, SHUT_RDWR)
                return
            }
            start += sent
        }
    }
    shutdown(other, SHUT_WR)
}

guard CommandLine.arguments.count == 2, let port = UInt16(CommandLine.arguments[1]), port < .max else { fail("usage: printer-relay <port>") }
let outside = open(port), inside = open(port + 1)
print("Joining ports \(port) and \(port + 1).")
while true {
    let printer = next(inside), caller = next(outside)
    Thread.detachNewThread {
        let both = DispatchGroup()
        for (one, other) in [(caller, printer), (printer, caller)] {
            both.enter()
            Thread.detachNewThread {
                pass(from: one, to: other)
                both.leave()
            }
        }
        both.wait()
        close(caller)
        close(printer)
    }
}
