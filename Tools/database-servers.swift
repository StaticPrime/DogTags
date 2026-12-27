// Starts database servers with nothing in them for `-DTDatabaseCheck YES -DTDatabaseOnly servers`, and does there what the check asks for: it's the
// somebody else who changes the people, renames a column or stops the server, since DogTags itself only reads. PostgreSQL is this Mac's own copy, in
// a folder of its own; MySQL, MariaDB and SQL Server are containers called "dogtags-test-sc-…". Each is on 127.0.0.1 only, with a certificate it made
// itself and a password nobody's told. No other server or container is touched. The check finds them, and asks, by pasteboards with names of their
// own; the clipboard isn't touched.
//
//   database-servers <folder> <seconds> [postgres,mysql,mariadb,sqlserver]
//
// Makes <folder>, which mustn't be there yet, and leaves it. The servers it started stop after <seconds>, or when it's stopped (Control-C).

import AppKit

guard CommandLine.arguments.count >= 3, let seconds = Double(CommandLine.arguments[2]) else { fatalError("usage: database-servers.swift <new folder> <seconds> [names]") }
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
guard !FileManager.default.fileExists(atPath: folder.path) else { fatalError("\(folder.path) is there already") }
let password = "Aa1" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
let programs = "/opt/homebrew/opt/postgresql@18/bin", data = folder.appendingPathComponent("postgres").path

struct Server {
    let name: String, port: Int
    /// What starts it, what runs statements in it as its owner, and what stops it.
    let start: [String], client: [String], stop: [String]
    /// What stops it without a word and starts it again with everything it had.
    let restart: [String]
    /// What makes it say nothing, and go on.
    var pause: [String] = [], resume: [String] = []
}

func container(_ name: String, _ port: Int, _ inside: Int, _ memory: String, _ image: String, _ settings: [String], _ options: [String] = [], client: [String]) -> Server {
    let own = "dogtags-test-sc-\(name)"
    return Server(name: name, port: port, start: ["docker", "run", "-d", "--rm", "--name", own, "--memory", memory, "-p", "127.0.0.1:\(port):\(inside)"] + settings.flatMap { ["-e", $0] } + [image] + options,
                  client: ["docker", "exec", "-i", "-e", "MYSQL_PWD", "-e", "SQLCMDPASSWORD", own] + client, stop: ["docker", "stop", "-t", "2", own], restart: ["docker", "restart", "-t", "0", own],
                  pause: ["docker", "pause", own], resume: ["docker", "unpause", own])
}
let all = [
    Server(name: "postgres", port: 55440, start: ["\(programs)/pg_ctl", "-D", data, "-w", "-l", data + "/log", "start"],
           client: ["\(programs)/psql", "-h", "127.0.0.1", "-p", "55440", "-U", "postgres", "-d", "postgres", "-X", "-A", "-t", "-q", "-v", "ON_ERROR_STOP=1"],
           stop: ["\(programs)/pg_ctl", "-D", data, "-m", "fast", "stop"], restart: ["\(programs)/pg_ctl", "-D", data, "-w", "-m", "immediate", "-l", data + "/log", "restart"]),
    container("mysql", 55441, 3306, "1g", "mysql:8.4", ["MYSQL_ROOT_PASSWORD"], client: ["mysql", "--default-character-set=utf8mb4", "-h", "127.0.0.1", "-uroot", "-N", "-B"]),
    container("mariadb", 55442, 3306, "1g", "mariadb:11", ["MARIADB_ROOT_PASSWORD"], ["--log-bin"], client: ["mariadb", "--default-character-set=utf8mb4", "-h", "127.0.0.1", "-uroot", "-N", "-B"]),
    container("sqlserver", 55443, 1433, "3g", "mcr.microsoft.com/mssql/server:2022-latest", ["ACCEPT_EULA=Y", "MSSQL_SA_PASSWORD"], client: ["/opt/mssql-tools18/bin/sqlcmd", "-C", "-S", "127.0.0.1", "-U", "sa", "-b", "-I", "-h", "-1", "-W"]),
]
let wanted = CommandLine.arguments.count > 3 ? CommandLine.arguments[3].components(separatedBy: ",") : all.map(\.name), servers = all.filter { wanted.contains($0.name) }

/// Runs a program to its end. The password's in its environment, where nobody else can list it.
@discardableResult @Sendable
func run(_ command: [String], _ input: String = "") -> (isDone: Bool, words: String) {
    guard !command.isEmpty else { return (false, "this server can’t do that") }
    let process = Process(), write = Pipe(), words = folder.appendingPathComponent(UUID().uuidString)
    FileManager.default.createFile(atPath: words.path, contents: nil)
    defer { unlink(words.path) }
    // (To a file: a server that's started keeps its end open.)
    guard let said = try? FileHandle(forWritingTo: words) else { return (false, "no file for what it says") }
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = command
    process.environment = ProcessInfo.processInfo.environment.merging(["PGPASSWORD", "MYSQL_PWD", "SQLCMDPASSWORD", "MYSQL_ROOT_PASSWORD", "MARIADB_ROOT_PASSWORD", "MSSQL_SA_PASSWORD"].map { ($0, password) }) { $1 }
    (process.standardInput, process.standardOutput, process.standardError) = (write, said, said)
    do { try process.run() } catch { return (false, "\(error)") }
    write.fileHandleForWriting.write(Data(input.utf8))
    try? write.fileHandleForWriting.close()
    process.waitUntilExit()
    return (process.terminationStatus == 0, ((try? String(contentsOf: words, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
}

func tell(_ server: Server, _ statement: String) -> (isDone: Bool, words: String) { run(server.client, statement + (server.name == "sqlserver" ? "\nGO\n" : "\n")) }

nonisolated(unsafe) var started: [Server] = []
func end(_ status: Int32 = 0) -> Never {
    for name in ["", ".ask", ".answer"] { NSPasteboard(name: .init("DTDatabaseServers\(name)")).releaseGlobally() }
    for server in started { run(server.stop) }
    exit(status)
}
signal(SIGPIPE, SIG_IGN)
let stops = [SIGTERM, SIGINT].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler { end() }
    source.resume()
    return source
}
DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { end() }

try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
if wanted.contains("postgres") {
    let word = folder.appendingPathComponent("word").path
    try Data(password.utf8).write(to: URL(fileURLWithPath: word))
    guard run(["\(programs)/initdb", "-D", data, "-U", "postgres", "--auth=scram-sha-256", "--pwfile=\(word)", "--encoding=UTF8", "--locale=C"]).isDone,
          run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=database.test", "-keyout", data + "/server.key", "-out", data + "/server.crt"]).isDone else { end(1) }
    unlink(word)
    chmod(data + "/server.key", 0o600)
    let settings = "\nlisten_addresses = '127.0.0.1'\nport = 55440\nunix_socket_directories = ''\nssl = on\nautovacuum = off\nshared_buffers = 32MB\n"
    let file = try FileHandle(forWritingTo: URL(fileURLWithPath: data + "/postgresql.conf"))
    file.seekToEndOfFile()
    file.write(Data(settings.utf8))
    try file.close()
}
for server in servers {
    let start = run(server.start)
    guard start.isDone else { print("\(server.name) didn’t start: \(start.words)"); end(1) }
    started.append(server)
}
/// Waits until a server that has just been started answers.
func answers(_ server: Server) -> Bool {
    let limit = Date(timeIntervalSinceNow: 150)
    while !tell(server, "SELECT 1").isDone {
        guard Date() < limit else { return false }
        Thread.sleep(forTimeInterval: 0.5)
    }
    return true
}
for server in servers {
    guard answers(server) else { print("\(server.name) doesn’t answer"); end(1) }
    print("\(server.name) is on 127.0.0.1:\(server.port)")
}

func put(_ thing: Any, on name: String) {
    let pasteboard = NSPasteboard(name: .init("DTDatabaseServers\(name)"))
    pasteboard.clearContents()
    pasteboard.setData(try! JSONSerialization.data(withJSONObject: thing), forType: .string)
}
put(Dictionary(uniqueKeysWithValues: servers.map { ($0.name, $0.port) }), on: "")
let asked = NSPasteboard(name: .init("DTDatabaseServers.ask"))
asked.clearContents()
var last = asked.changeCount, done = ""
print("ready")
fflush(stdout)

while true {
    Thread.sleep(forTimeInterval: 0.01)
    let count = asked.changeCount
    // (It's emptied before the next question is put there.)
    guard count != last, let question = asked.data(forType: .string).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: String], let id = question["id"], id != done else { continue }
    (last, done) = (count, id)
    guard let server = started.first(where: { $0.name == question["server"] }) else { put(["id": id, "failed": "there’s no such server"], on: ".answer"); continue }
    let answer: (isDone: Bool, words: String) = switch question["do"] {
    case "restart": run(server.restart).isDone && answers(server) ? (true, "") : (false, "it didn’t come back")
    case "pause": run(server.pause)
    case "resume": run(server.resume)
    default: tell(server, question["statement"] ?? "")
    }
    put(["id": id, answer.isDone ? "words" : "failed": answer.words], on: ".answer")
}
