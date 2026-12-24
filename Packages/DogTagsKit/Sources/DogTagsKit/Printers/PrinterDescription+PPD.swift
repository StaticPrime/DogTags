import CoreGraphics
import Foundation

extension PrinterDescription {
    /// The largest PPD file that's read, and the most of what's in one that's kept.
    static let sizeLimit = 4 << 20, optionLimit = 2_000, choiceLimit = 5_000, conflictLimit = 50_000, fileLimit = 200

    /// Reads a PPD file (Adobe's format 4.3 with CUPS's additions), compressed or not. A damaged file gives what can be read of it;
    /// one that isn't a PPD throws. The PostScript in it is never run.
    public init(ppd data: Data) throws {
        guard data.count <= Self.sizeLimit else { throw PrinterDescriptionError.tooLarge }
        let data = try Self.unpacked(data)
        self = try data.withUnsafeBytes { raw in
            try raw.withMemoryRebound(to: UInt8.self) { bytes in
                var start = 0
                if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { start = 3 }
                let contents = UnsafeBufferPointer(rebasing: bytes[start...])
                guard Self.isDescription(contents) else { throw PrinterDescriptionError.notADescription }
                var reader = PPDReader(contents)
                return reader.read()
            }
        }
    }

    /// Whether the file says it's a PPD, on one of its first lines.
    private static func isDescription(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let mark = Array("*PPD-Adobe".utf8)
        var place = 0
        while place < min(bytes.count, 1_024) {
            if bytes[place...].starts(with: mark) { return true }
            while place < bytes.count, !PPDScanner.isLineEnd(bytes[place]) { place += 1 }
            place += 1
        }
        return false
    }

    /// The contents of a gzip file, which is how many makers' installers leave their PPDs; other files as they are.
    private static func unpacked(_ data: Data) throws -> Data {
        try data.withUnsafeBytes { bytes in
            guard bytes.count > 2, bytes[0] == 0x1F, bytes[1] == 0x8B else { return data }
            guard bytes.count >= 18, bytes[2] == 8 else { throw PrinterDescriptionError.notADescription }
            let flags = bytes[3], end = bytes.count - 8
            var start = 10
            if flags & 4 != 0 { start += 2 + Int(bytes.zipUInt16(at: start)) }
            for flag: UInt8 in [8, 16] where flags & flag != 0 {
                while start < end, bytes[start] != 0 { start += 1 }
                start += 1
            }
            if flags & 2 != 0 { start += 2 }
            guard start < end else { throw PrinterDescriptionError.notADescription }
            let size = Int(bytes.zipUInt32(at: end + 4))
            guard size <= sizeLimit else { throw PrinterDescriptionError.tooLarge }
            guard let contents = try? ZipDeflate.decompress(UnsafeRawBufferPointer(rebasing: bytes[start..<end]), expectedSize: size),
                  ZipCRC32.checksum(contents) == bytes.zipUInt32(at: end) else { throw PrinterDescriptionError.notADescription }
            return contents
        }
    }
}

/// Puts a PPD's entries together into a description.
private struct PPDReader {
    private let bytes: UnsafeBufferPointer<UInt8>
    private var encoding = PPDEncoding.westernISO
    private var result = PrinterDescription()

    private var options: [PrinterDescription.Option] = []
    private var places: [String: Int] = [:]
    /// The choices each option has so far, since files repeat them.
    private var known: [Set<String>] = []
    /// The option whose choices are being listed.
    private var open: (keyword: String, place: Int)?
    private var groups: [String] = []
    private var defaults: [String: String] = [:]

    private var sizes: [String: (size: CGSize, title: String)] = [:]
    private var sizeOrder: [String] = []
    private var areas: [String: CGRect] = [:]
    private var margins: [Double] = []
    private var conflicts: [[PrinterDescription.Conflict.Part]] = []
    /// CUPS goes by `cupsFilter2` alone in a file that has it.
    private var programs: [String] = [], newerPrograms: [String] = [], hasNewerPrograms = false
    private var shortName = "", product = ""

    init(_ bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    mutating func read() -> PrinterDescription {
        findEncoding()
        var scanner = PPDScanner(bytes)
        while let entry = scanner.next() { take(entry) }
        finish()
        return result
    }

    private mutating func findEncoding() {
        var scanner = PPDScanner(bytes)
        while let entry = scanner.next() {
            switch word(entry.keyword) {
            case "LanguageEncoding":
                encoding = PPDEncoding(named: word(entry.value))
                return
            case "OpenUI", "OpenGroup": return
            default: break
            }
        }
    }

    // MARK: Text

    /// A keyword, or a driver's word for a choice.
    private func word(_ range: Range<Int>) -> String { encoding.string(bytes[range], hexadecimal: false) }

    /// Words to show, which may have bytes written in hexadecimal.
    private func title(_ range: Range<Int>, or other: String = "") -> String {
        guard !range.isEmpty else { return other }
        let text = encoding.string(bytes[range].prefix(2_000), hexadecimal: true)
        return text.isEmpty ? other : String(text.prefix(200))
    }

    private func isTrue(_ range: Range<Int>) -> Bool { word(range).lowercased() == "true" }

    /// A file's words between spaces, tabs and new lines.
    private func words(in range: Range<Int>) -> [Range<Int>] {
        var words: [Range<Int>] = [], place = range.lowerBound
        while place < range.upperBound {
            while place < range.upperBound, PPDScanner.isSpace(bytes[place]) { place += 1 }
            let start = place
            while place < range.upperBound, !PPDScanner.isSpace(bytes[place]) { place += 1 }
            if start < place { words.append(start..<place) }
        }
        return words
    }

    /// `count` numbers, or nil when there aren't that many ordinary ones.
    private func numbers(_ count: Int, in range: Range<Int>) -> [Double]? {
        guard range.count < 1_000 else { return nil }
        let numbers = words(in: range).prefix(count).compactMap { Double(word($0)) }.filter { abs($0) <= 100_000 }
        return numbers.count == count ? numbers : nil
    }

    /// A name and what follows its slash: "Lamination/Lamination Options".
    private func named(_ range: Range<Int>) -> (name: String, title: String) {
        let slash = bytes[range].firstIndex(of: PPDScanner.slash) ?? range.upperBound
        let name = word(range.lowerBound..<slash)
        return (name, title(min(slash + 1, range.upperBound)..<range.upperBound, or: name))
    }

    // MARK: Entries

    private mutating func take(_ entry: PPDEntry) {
        let keyword = word(entry.keyword)
        if let open, keyword == open.keyword {
            addChoice(entry, to: open.place)
            return
        }
        switch keyword {
        case "OpenUI", "JCLOpenUI": openOption(entry)
        case "CloseUI", "JCLCloseUI": open = nil
        case "OpenGroup":
            open = nil
            groups = [named(entry.value.isEmpty ? entry.option : entry.value).title]
        case "OpenSubGroup":
            open = nil
            if groups.count < 10 { groups.append(named(entry.value.isEmpty ? entry.option : entry.value).title) }
        case "CloseSubGroup": if groups.count > 1 { groups.removeLast() }
        case "CloseGroup": groups = []
        case "UIConstraints", "NonUIConstraints", "cupsUIConstraints": addConflict(entry.value)
        case "PaperDimension": addSize(entry)
        case "ImageableArea":
            if let area = numbers(4, in: entry.value), area[0] < area[2], area[1] < area[3], areas.count < PrinterDescription.choiceLimit {
                areas[word(entry.option)] = CGRect(x: area[0], y: area[1], width: area[2] - area[0], height: area[3] - area[1])
            }
        case "HWMargins": margins = numbers(4, in: entry.value) ?? []
        case "cupsFilter", "cupsPreFilter": Self.add(program(in: entry.value), to: &programs)
        case "cupsFilter2":
            hasNewerPrograms = true
            Self.add(program(in: entry.value), to: &newerPrograms)
        case "cupsICCProfile":
            var path = word(entry.value)
            if !path.isEmpty, !path.hasPrefix("/") { path = "/usr/share/cups/profiles/" + path }
            Self.add(path, to: &result.files)
            Self.add(path, to: &result.colorProfiles)
        case "APDialogExtension":
            let path = word(entry.value)
            if path.hasPrefix("/") { Self.add(path, to: &result.files) }
        case "Manufacturer": result.manufacturer = title(entry.value)
        case "ModelName": result.modelName = title(entry.value)
        case "NickName": result.nickName = title(entry.value)
        case "ShortNickName": shortName = title(entry.value)
        case "Product": if product.isEmpty { product = title(entry.value).trimmingCharacters(in: CharacterSet(charactersIn: "() ")) }
        case "FileVersion": result.version = title(entry.value)
        case "1284DeviceID": result.deviceID = Self.deviceID(word(entry.value))
        case "ColorDevice": result.isColor = word(entry.value).lowercased() != "false"
        case "APAirPrint": result.isAirPrint = isTrue(entry.value)
        case "APScannerOnly": result.isScannerOnly = isTrue(entry.value)
        default:
            if keyword.hasPrefix("Default") { defaults[String(keyword.dropFirst(7))] = named(entry.value).name }
        }
    }

    private mutating func openOption(_ entry: PPDEntry) {
        open = nil
        var keyword = word(entry.option)
        if keyword.hasPrefix("*") { keyword.removeFirst() }
        // PageRegion is PageSize over again, for paper fed by hand.
        guard !keyword.isEmpty, keyword != "PageRegion" else { return }
        if let place = places[keyword] {
            open = (keyword, place)
            return
        }
        guard options.count < PrinterDescription.optionLimit else { return }
        let kind: PrinterDescription.Option.Kind = switch word(entry.value).lowercased() {
        case "boolean": .boolean
        case "pickmany": .pickMany
        default: .pickOne
        }
        open = (keyword, options.count)
        places[keyword] = options.count
        options.append(.init(keyword: keyword, title: title(entry.translation, or: keyword), group: groups.last, kind: kind, choices: []))
        known.append([])
    }

    private mutating func addChoice(_ entry: PPDEntry, to place: Int) {
        let id = word(entry.option)
        guard !id.isEmpty, options[place].choices.count < PrinterDescription.choiceLimit, known[place].insert(id).inserted else { return }
        options[place].choices.append(.init(id: id, title: title(entry.translation, or: id)))
    }

    private mutating func addSize(_ entry: PPDEntry) {
        let id = word(entry.option)
        guard !id.isEmpty, let size = numbers(2, in: entry.value), size[0] > 0, size[1] > 0, sizes[id] == nil,
              sizes.count < PrinterDescription.choiceLimit else { return }
        sizes[id] = (CGSize(width: size[0], height: size[1]), title(entry.translation, or: id))
        sizeOrder.append(id)
    }

    /// `*PageSize Env10 *InputSlot Tray2`: options, each with a choice or without one.
    private mutating func addConflict(_ range: Range<Int>) {
        guard conflicts.count < PrinterDescription.conflictLimit else { return }
        var parts: [PrinterDescription.Conflict.Part] = []
        for place in words(in: range) {
            if bytes[place.lowerBound] == PPDScanner.star {
                guard parts.count < 32 else { return }
                parts.append(.init(keyword: word((place.lowerBound + 1)..<place.upperBound), choice: nil))
            } else if let last = parts.indices.last, parts[last].choice == nil {
                parts[last].choice = word(place)
            }
        }
        if parts.count > 1 { conflicts.append(parts) }
    }

    /// The program in `source/type [destination/type] cost [maxsize(bytes)] program`, whose path may have spaces in it; nil for "-",
    /// which is none.
    private func program(in range: Range<Int>) -> String? {
        let words = words(in: range)
        guard var first = words.last else { return nil }
        let isNumber = { (word: Range<Int>) in bytes[word].allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) } }
        if let cost = words.prefix(3).firstIndex(where: isNumber), cost + 1 < words.count {
            first = words[cost + 1]
            if bytes[first].starts(with: Array("maxsize(".utf8)), let close = words[(cost + 1)...].firstIndex(where: { bytes[$0].last == UInt8(ascii: ")") }) {
                guard close + 1 < words.count else { return nil }
                first = words[close + 1]
            }
        }
        let program = word(first.lowerBound..<(words.last?.upperBound ?? first.upperBound))
        return program == "-" ? nil : program
    }

    private static func add(_ file: String?, to files: inout [String]) {
        if let file, !file.isEmpty, files.count < PrinterDescription.fileLimit, !files.contains(file) { files.append(file) }
    }

    /// "MFG:IDP;MDL:SMART-21 Printer;" by key, with the long names some printers give the keys made the short ones.
    private static func deviceID(_ text: String) -> [String: String] {
        let short = ["MANUFACTURER": "MFG", "MODEL": "MDL", "COMMAND SET": "CMD", "CLASS": "CLS", "DESCRIPTION": "DES", "SERIALNUMBER": "SN", "SERN": "SN"]
        var result: [String: String] = [:]
        for part in text.split(separator: ";").prefix(50) {
            guard let colon = part.firstIndex(of: ":") else { continue }
            let key = part[..<colon].trimmingCharacters(in: .whitespaces).uppercased()
            let value = part[part.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !value.isEmpty, result[short[key] ?? key] == nil { result[short[key] ?? key] = value }
        }
        return result
    }

    // MARK: Putting it together

    private mutating func finish() {
        for place in options.indices {
            guard let choice = defaults[options[place].keyword] else { continue }
            // "Unknown", or a choice that isn't there, is no default.
            options[place].defaultChoice = known[place].contains(choice) ? choice
                : options[place].choices.first { $0.id.caseInsensitiveCompare(choice) == .orderedSame }?.id
        }
        let paper = places["PageSize"].map { options[$0] }
        result.options = options.filter { !$0.choices.isEmpty }
        result.defaultPaper = paper?.defaultChoice
        let listed = paper?.choices ?? sizeOrder.map { PrinterDescription.Choice(id: $0, title: sizes[$0]?.title ?? $0) }
        result.papers = listed.compactMap { choice in
            guard let (size, title) = sizes[choice.id] else { return nil }
            return .init(id: choice.id, title: choice.title == choice.id ? title : choice.title, size: size, printable: printable(choice.id, size: size))
        }
        finishConflicts()
        result.programs = hasNewerPrograms ? newerPrograms : programs
        if let resolution = defaults["Resolution"], !resolution.isEmpty, resolution != "Unknown" { result.defaultResolution = resolution }
        if result.modelName.isEmpty { result.modelName = [shortName, product, result.deviceID["MDL"] ?? ""].first { !$0.isEmpty } ?? "" }
        if result.nickName.isEmpty { result.nickName = shortName }
        if result.manufacturer.isEmpty { result.manufacturer = result.deviceID["MFG"] ?? "" }
    }

    private func printable(_ id: String, size: CGSize) -> CGRect? {
        let paper = CGRect(origin: .zero, size: size)
        var area = areas[id]
        if area == nil, margins.count == 4 {
            let width = size.width - margins[0] - margins[2], height = size.height - margins[1] - margins[3]
            if width > 0, height > 0 { area = CGRect(x: margins[0], y: margins[1], width: width, height: height) }
        }
        guard let inside = area?.intersection(paper), !inside.isEmpty else { return nil }
        return inside
    }

    private mutating func finishConflicts() {
        var seen: Set<Set<PrinterDescription.Conflict.Part>> = []
        for parts in conflicts {
            let parts = parts.map { part in
                var part = part
                if part.keyword == "PageRegion" { part.keyword = "PageSize" }
                // "*CustomPageSize True" is a size typed in for PageSize.
                if part.keyword.hasPrefix("Custom"), part.choice == "True", places[part.keyword] == nil {
                    part = .init(keyword: String(part.keyword.dropFirst(6)), choice: "Custom")
                }
                return part
            }
            guard Set(parts.map(\.keyword)).count == parts.count, seen.insert(Set(parts)).inserted else { continue }
            result.conflicts.append(.init(parts))
        }
    }
}
