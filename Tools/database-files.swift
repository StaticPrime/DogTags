// Makes SQLite files with invented people in them, outside the app's own folder, for `-DTDatabaseCheck YES -DTDatabaseOutside choose` (and then
// `again`): one that this program goes on having open, and one left behind by a program that ended without closing it. Each has its latest changes in
// a "-wal" file beside it. The check is let in to them as when somebody drops them on the app, by pasteboards with names of their own; the
// clipboard isn't touched.
//
//   database-files <folder> <seconds>    Makes <folder>, which mustn't be there yet, and deletes it after <seconds>, or when it's stopped.

import AppKit
import SQLite3

guard CommandLine.arguments.count == 3, let seconds = Double(CommandLine.arguments[2]) else { fatalError("usage: database-files.swift <new folder> <seconds>") }
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
guard !FileManager.default.fileExists(atPath: root.path) else { fatalError("\(root.path) is there already") }
let open = root.appendingPathComponent("Open", isDirectory: true), left = root.appendingPathComponent("Left", isDirectory: true)
for folder in [open, left] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

var database: OpaquePointer?
let file = open.appendingPathComponent("People.sqlite")
func run(_ statement: String) { guard sqlite3_exec(database, statement, nil, nil, nil) == SQLITE_OK else { fatalError(String(cString: sqlite3_errmsg(database))) } }
guard sqlite3_open(file.path, &database) == SQLITE_OK else { fatalError("the file can't be made") }
run("PRAGMA journal_mode = WAL")
run("CREATE TABLE staff (\"Full Name\" TEXT, Level INTEGER, \"ID Number\" TEXT)")
run("INSERT INTO staff VALUES ('Ana Silva', 1, 'E-001'), ('Bo Chen', 2, 'E-002')")
run("PRAGMA wal_checkpoint(TRUNCATE)")
run("PRAGMA wal_autocheckpoint = 0")
run("INSERT INTO staff VALUES ('Hana Sato', 2, 'E-009')")
for end in ["", "-wal", "-shm"] { try FileManager.default.copyItem(atPath: file.path + end, toPath: left.appendingPathComponent("People.sqlite").path + end) }

func put(_ things: [any NSPasteboardWriting], on name: String) {
    let pasteboard = NSPasteboard(name: .init("DTDatabaseOutside.\(name)"))
    pasteboard.clearContents()
    guard pasteboard.writeObjects(things) else { fatalError("nothing could be put on \(name)") }
}
let places = ["open": open, "left": left]
for (name, folder) in places {
    let file = folder.appendingPathComponent("People.sqlite")
    put([file as NSURL], on: name)
    put([folder as NSURL], on: "\(name).folder")
    put([file.path as NSString], on: "\(name).path")
}

func end() -> Never {
    for name in places.keys.flatMap({ [$0, "\($0).folder", "\($0).path"] }) { NSPasteboard(name: .init("DTDatabaseOutside.\(name)")).releaseGlobally() }
    sqlite3_close(database)
    try? FileManager.default.removeItem(at: root)
    exit(0)
}
let stops = [SIGTERM, SIGINT].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { end() }
    source.resume()
    return source
}
DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { end() }
print("ready")
fflush(stdout)
dispatchMain()
