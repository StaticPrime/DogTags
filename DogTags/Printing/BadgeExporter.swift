import CoreGraphics
import DogTagsKit
import Foundation

/// Why an export or a PDF didn't work.
nonisolated enum ExportProblem: LocalizedError, Equatable {
    case cannotWrite
    case cannotDraw(String)

    var errorDescription: String? {
        switch self {
        case .cannotWrite: "The file couldn’t be written. The disk may be full, or it may not be allowed there."
        case let .cannotDraw(name): "“\(name)” couldn’t be drawn as a picture."
        }
    }
}

/// Files that are whole or not there at all: each is made in the app's temporary folder first, so one that's canceled or fails
/// leaves nothing behind, and the file it replaces stays until then.
nonisolated enum FinishedFile {
    @concurrent static func write(to url: URL, _ make: @Sendable (URL) async throws -> Void) async throws {
        let working = FileManager.default.temporaryDirectory.appendingPathComponent("DogTags-\(UUID().uuidString)").appendingPathExtension(url.pathExtension)
        defer { try? FileManager.default.removeItem(at: working) }
        try await make(working)
        try Task.checkCancellation()
        try save(Data(contentsOf: working, options: .mappedIfSafe), to: url)
    }

    static func save(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch let error as CocoaError where error.code == .fileWriteNoPermission {
            // Some disks and folders take a file but not the working copy that's put in its place.
            try data.write(to: url)
        }
    }
}

/// An export of many people's badges: one PDF with all of them, or a file or two each, named after them.
nonisolated struct BadgeExporter: Sendable {
    enum Format: Hashable, Sendable {
        case pdf(includesBleed: Bool)
        case png(dpi: Double)

        var fileExtension: String { if case .pdf = self { "pdf" } else { "png" } }
    }

    /// One file of an export with a file each.
    struct File: Hashable, Sendable {
        let name: String
        /// Whose badge it is, by their place in `records`; nil for the design's own.
        let record: Int?
        let sides: [SideKind]
    }

    let run: BadgeRun
    /// Nobody, for the design alone.
    let records: [BadgeRecord]
    let sides: [SideKind]
    let format: Format
    /// The files when there's one or more each. No two have the same name.
    let files: [File]

    /// - Parameter baseName: What the badge is called, for the design's own files.
    init(run: BadgeRun, choice: BadgeChoice, sides: [SideKind], format: Format, baseName: String) {
        self.run = run
        self.sides = sides
        self.format = format
        let records = run.records(choice), isDoubleSided = run.design.isDoubleSided
        self.records = records
        let names = choice == .design ? [ExportFileNames.safe(baseName)] : ExportFileNames.unique(run.people(records).map(\.name))
        files = names.enumerated().flatMap { index, name -> [File] in
            let record = choice == .design ? nil : index
            switch format {
            case .pdf: return [File(name: "\(name).pdf", record: record, sides: sides)]
            case .png:
                // A picture is of one side, and says which when the card has two.
                return sides.map { File(name: isDoubleSided ? BadgeExport.fileName(name, side: $0, fileExtension: "png") : "\(name).png", record: record, sides: [$0]) }
            }
        }
    }

    /// How many badges are exported.
    var count: Int { max(records.count, 1) }

    private var options: RenderOptions {
        var options = RenderOptions.print
        if case .pdf(true) = format { options.bleed = run.design.margins.bleed }
        options.document = RenderDocument()
        return options
    }

    /// Writes one PDF: each person's front and then their back.
    @concurrent func writePDF(to url: URL, progress: WorkProgress) async throws {
        let options = options, pages = BadgePages(records: records, sides: sides)
        try await FinishedFile.write(to: url) { working in
            guard let pdf = PDFPages(url: working) else { throw ExportProblem.cannotWrite }
            for index in 0..<count {
                try Task.checkCancellation()
                let badge = autoreleasepool { run.badge(for: records.isEmpty ? nil : records[index]) }
                for side in pages.sides {
                    pdf.addPage(size: badge.size, bleed: options.bleed) { CardRenderer.draw(side, of: badge, assets: run.assets, in: $0, options: options) }
                }
                progress.add()
            }
            guard pdf.finish() else { throw ExportProblem.cannotWrite }
        }
    }

    /// Writes a file or two for each person into a folder, a few at a time. The files written before it's canceled, or before one
    /// fails, stay; `progress` counts them.
    @concurrent func writeFiles(to folder: URL, progress: WorkProgress) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            var next = 0
            func addNext() {
                guard next < files.count else { return }
                let file = files[next]
                next += 1
                group.addTask {
                    try await PictureWork.run { try write(file, to: folder) }
                    progress.add()
                }
            }
            for _ in 0..<PictureWork.parallelism * 2 { addNext() }
            while try await group.next() != nil { addNext() }
        }
    }

    private func write(_ file: File, to folder: URL) throws {
        let badge = run.badge(for: file.record.map { records[$0] }), url = folder.appendingPathComponent(file.name)
        switch format {
        case .pdf:
            try FinishedFile.save(CardRenderer.pdfData(of: file.sides, in: badge, assets: run.assets, options: options), to: url)
        case let .png(dpi):
            guard let side = file.sides.first, let data = BadgeExport.pngData(of: side, in: badge, assets: run.assets, dpi: dpi) else {
                throw ExportProblem.cannotDraw(file.name)
            }
            try FinishedFile.save(data, to: url)
        }
    }

    /// The files that would be written over in a folder.
    func existing(in folder: URL) -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            // A drop box takes files and doesn't list them, but each can be asked for by its name.
            return files.map(\.name).filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        }
        let there = Set(names.map(Self.key))
        return files.map(\.name).filter { there.contains(Self.key($0)) }
    }

    /// What names are compared by on most Macs' disks.
    private static func key(_ name: String) -> String { name.folding(options: .caseInsensitive, locale: nil).precomposedStringWithCanonicalMapping }
}
