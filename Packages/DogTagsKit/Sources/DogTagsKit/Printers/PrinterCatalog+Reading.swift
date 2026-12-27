import Foundation

// Reading the makers' files. Unlike a badge, which opens with whatever can be read of it, a maker's file is read strictly: a
// misspelled property or a number that can't be right is a mistake someone wants to hear about. In the app a file with a mistake
// leaves that maker out; the tests fail with the file's name and what's wrong with it.

/// What's wrong with a maker's file.
public struct PrinterCatalogError: Error, Hashable, Sendable {
    /// "idp.json".
    public var file: String
    /// Where in it: "models › smart-51 › sides"; empty for the file as a whole.
    public var place: String
    /// "should be 1 or 2, not 3".
    public var reason: String

    public init(file: String, place: String = "", reason: String) {
        self.file = file
        self.place = place
        self.reason = reason
    }
}

extension PrinterCatalogError: LocalizedError, CustomStringConvertible {
    public var errorDescription: String? { place.isEmpty ? "\(file): \(reason)" : "\(file), \(place): \(reason)" }
    public var description: String { errorDescription ?? file }
}

extension PrinterCatalog {
    /// The catalog that comes with DogTags, read once. Empty if its files are missing, and printers then print as they always have.
    public static let standard = PrinterCatalog(makers: standardFolder.map { read(folder: $0).makers } ?? [])

    /// Reads every maker's file in a folder, in the order of their names, along with what's wrong with those that can't be read.
    public static func read(folder: URL) -> (makers: [PrinterMaker], mistakes: [PrinterCatalogError]) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var makers: [PrinterMaker] = [], mistakes: [PrinterCatalogError] = []
        for file in files.filter({ $0.pathExtension.lowercased() == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = file.lastPathComponent
            do throws(PrinterCatalogError) {
                guard let data = try? Data(contentsOf: file) else { throw PrinterCatalogError(file: name, reason: "can’t be opened") }
                makers.append(try readMaker(data, file: name))
            } catch {
                mistakes.append(error)
            }
        }
        return (makers, mistakes)
    }

    /// Reads a maker's file.
    public static func readMaker(_ data: Data, file: String) throws(PrinterCatalogError) -> PrinterMaker {
        guard data.count <= CatalogLimits.fileSize else { throw PrinterCatalogError(file: file, reason: "is too large") }
        let maker: PrinterMaker
        do {
            maker = try JSONDecoder().decode(PrinterMaker.self, from: data)
        } catch {
            throw PrinterCatalogError(error, file: file, data: data)
        }
        guard file == maker.id + ".json" else {
            throw PrinterCatalogError(file: file, place: "id", reason: "should be the file’s name, not “\(maker.id)”")
        }
        return maker
    }

    /// The folder of makers' files.
    static let standardFolder: URL? = KitResources.folder("Printers")
}

/// The Kit's own files.
enum KitResources {
    /// One of their folders, wherever they are: in the app, or beside the tests. `Bundle.module` stops the app when they're missing, so
    /// it isn't used.
    static func folder(_ name: String) -> URL? {
        let kit = Bundle(for: KitMarker.self)
        let places = [Bundle.main.resourceURL, Bundle.main.bundleURL, kit.resourceURL, kit.bundleURL, kit.bundleURL.deletingLastPathComponent()]
        for place in places.compactMap({ $0 }) {
            let bundle = Bundle(url: place.appendingPathComponent("DogTagsKit_DogTagsKit.bundle"))
            guard let folder = bundle?.resourceURL?.appendingPathComponent(name) else { continue }
            if (try? folder.checkResourceIsReachable()) == true { return folder }
        }
        return nil
    }
}

private final class KitMarker {}

/// What a maker's file is kept to. Each is far past anything a card printer needs.
enum CatalogLimits {
    static let fileSize = 1 << 20
    static let count = 500
    static let textLength = 500
    static let dotsPerInch: ClosedRange<Double> = 100...2400
    /// In millimeters.
    static let margin: ClosedRange<Double> = 0...10
}

// MARK: - Mistakes in plain words

extension PrinterCatalogError {
    init(_ error: Error, file: String, data: Data) {
        let context: DecodingError.Context, reason: String, last: (any CodingKey)?
        switch error {
        case DecodingError.keyNotFound(let key, let found): (context, reason, last) = (found, "is missing", key)
        case DecodingError.typeMismatch(let type, let found), DecodingError.valueNotFound(let type, let found):
            (context, reason, last) = (found, "should be \(Self.words(for: type))", nil)
        case DecodingError.dataCorrupted(let found):
            let detail = (found.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            (context, reason, last) = (found, detail.map { "isn’t written as JSON: \($0)" } ?? found.debugDescription, nil)
        default:
            self.init(file: file, reason: error.localizedDescription)
            return
        }
        self.init(file: file, place: Self.place(context.codingPath + (last.map { [$0] } ?? []), in: data), reason: reason)
    }

    /// Where a mistake is, with things in a list called by their ids: "models › smart-51 › sides".
    private static func place(_ path: [any CodingKey], in data: Data) -> String {
        var here = try? JSONSerialization.jsonObject(with: data), words: [String] = []
        for key in path {
            if let index = key.intValue {
                let list = here as? [Any]
                here = list.flatMap { $0.indices.contains(index) ? $0[index] : nil }
                let item = here as? [String: Any]
                words.append(item?["id"] as? String ?? item?["role"] as? String ?? "number \(index + 1)")
            } else {
                here = (here as? [String: Any])?[key.stringValue]
                words.append(key.stringValue)
            }
        }
        return words.joined(separator: " › ")
    }

    private static func words(for type: Any.Type) -> String {
        switch type {
        case is String.Type: "text in quotes"
        case is Bool.Type: "true or false"
        case is Int.Type: "a whole number"
        case is Double.Type: "a number"
        case is [String: String].Type, is [String: Any].Type: "a group in braces"
        default: String(describing: type).hasPrefix("Array") ? "a list in brackets" : "written another way (see PRINTERS.md)"
        }
    }
}

// MARK: - Strict decoding

private struct CatalogKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

private extension Decoder {
    /// The properties of something in a maker's file, refusing any that aren't in `Key`: they're misspelled, and would be missed.
    func properties<Key: CodingKey & CaseIterable>(_: Key.Type) throws -> KeyedDecodingContainer<Key> {
        let known = Set(Key.allCases.map(\.stringValue)), all = try container(keyedBy: CatalogKey.self)
        if let stranger = all.allKeys.map(\.stringValue).filter({ !known.contains($0) }).min() {
            throw DecodingError.dataCorrupted(.init(codingPath: codingPath + [CatalogKey(stringValue: stranger)],
                                                    debugDescription: "isn’t one of the properties here: \(known.sorted().joined(separator: ", "))"))
        }
        return try container(keyedBy: Key.self)
    }
}

private extension KeyedDecodingContainer {
    func mistake(_ key: Key, _ reason: String) -> DecodingError {
        .dataCorrupted(.init(codingPath: codingPath + [key], debugDescription: reason))
    }

    /// Text that isn't empty.
    func text(_ key: Key) throws -> String {
        let text = try decode(String.self, forKey: key)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw mistake(key, "is empty") }
        guard text.count <= CatalogLimits.textLength else { throw mistake(key, "is too long") }
        return text
    }

    /// A list of texts, none of them empty; empty when it's left out.
    func texts(_ key: Key) throws -> [String] {
        let texts = try list(key, of: String.self)
        guard texts.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw mistake(key, "has empty text in it") }
        guard texts.allSatisfy({ $0.count <= CatalogLimits.textLength }) else { throw mistake(key, "has text in it that’s too long") }
        return texts
    }

    func list<T: Decodable>(_ key: Key, of type: T.Type) throws -> [T] {
        let items = try decodeIfPresent([T].self, forKey: key) ?? []
        guard items.count <= CatalogLimits.count else { throw mistake(key, "has too many things in it") }
        return items
    }

    /// One of a fixed set of words.
    func word<T: RawRepresentable & CaseIterable>(_ key: Key, of type: T.Type) throws -> T? where T.RawValue == String {
        try decodeIfPresent(String.self, forKey: key).map { try word($0, key) }
    }

    func words<T: RawRepresentable & CaseIterable>(_ key: Key, of type: T.Type) throws -> [T]? where T.RawValue == String {
        try decodeIfPresent([String].self, forKey: key)?.prefix(CatalogLimits.count).map { try word($0, key) }
    }

    private func word<T: RawRepresentable & CaseIterable>(_ text: String, _ key: Key) throws -> T where T.RawValue == String {
        guard let value = T(rawValue: text) else {
            throw mistake(key, "should be \(T.allCases.map(\.rawValue).joined(separator: ", ")), not “\(text)”")
        }
        return value
    }

    func number(_ key: Key, in range: ClosedRange<Double>, or fallback: Double) throws -> Double {
        guard let number = try decodeIfPresent(Double.self, forKey: key) else { return fallback }
        guard range.contains(number) else { throw mistake(key, "should be from \(Int(range.lowerBound)) to \(Int(range.upperBound)), not \(number)") }
        return number
    }

    func whole(_ key: Key, in range: ClosedRange<Int>) throws -> Int? {
        guard let number = try decodeIfPresent(Int.self, forKey: key) else { return nil }
        guard range.contains(number) else { throw mistake(key, "should be from \(range.lowerBound) to \(range.upperBound), not \(number)") }
        return number
    }
}

extension PrinterMaker {
    enum CodingKeys: String, CodingKey, CaseIterable { case id, name, matches, usbVendors, alsoMakesOtherPrinters, drivers, direct, models }

    public init(from decoder: Decoder) throws {
        let file = try decoder.properties(CodingKeys.self)
        let vendors = try file.texts(.usbVendors).map { text in
            guard text.lowercased().hasPrefix("0x"), let vendor = Int(text.dropFirst(2), radix: 16), (1...0xFFFF).contains(vendor) else {
                throw file.mistake(.usbVendors, "should be written like “0x0C1F”, not “\(text)”")
            }
            return vendor
        }
        try self.init(id: file.text(.id), name: file.text(.name), matches: file.texts(.matches), usbVendors: vendors,
                      drivers: file.list(.drivers, of: PrinterDriver.self), models: file.list(.models, of: PrinterModel.self),
                      alsoMakesOtherPrinters: file.decodeIfPresent(Bool.self, forKey: .alsoMakesOtherPrinters) ?? false,
                      direct: file.list(.direct, of: PrinterDriver.self))
        guard !matches.isEmpty else { throw file.mistake(.matches, "is missing or empty") }
        guard drivers.allSatisfy({ $0.language == nil }) else { throw file.mistake(.drivers, "are the maker’s, which have no “language”") }
        guard direct.allSatisfy({ $0.language != nil }) else { throw file.mistake(.direct, "each need a “language”") }
        for model in models {
            guard let use = model.direct, !direct.contains(where: { $0.id == use.driver }) else { continue }
            throw file.mistake(.models, "has “\(model.id)”, whose “direct” names a driver that isn’t in this file’s “direct”: “\(use.driver)”")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var file = encoder.container(keyedBy: CodingKeys.self)
        try file.encode(id, forKey: .id)
        try file.encode(name, forKey: .name)
        try file.encode(matches, forKey: .matches)
        try file.encode(usbVendors.map { "0x" + String(format: "%04X", $0) }, forKey: .usbVendors)
        try file.encode(alsoMakesOtherPrinters, forKey: .alsoMakesOtherPrinters)
        try file.encode(drivers, forKey: .drivers)
        if !direct.isEmpty { try file.encode(direct, forKey: .direct) }
        try file.encode(models, forKey: .models)
    }
}

extension PrinterDriver {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, page, version, architectures, minimumSystem, maximumSystem, evidence, settings, resin, oneSided, twoSided, reportsSupplies, notes, language
    }

    public init(from decoder: Decoder) throws {
        let file = try decoder.properties(CodingKeys.self)
        let page = try file.decodeIfPresent(String.self, forKey: .page).map { text in
            guard let page = URL(string: text), page.scheme == "https", page.host()?.isEmpty == false else {
                throw file.mistake(.page, "should be a web address that starts with https://, not “\(text)”")
            }
            return page
        }
        try self.init(id: file.text(.id), name: file.text(.name), page: page, version: file.decodeIfPresent(String.self, forKey: .version),
                      architectures: file.words(.architectures, of: Architecture.self), minimumSystem: file.system(.minimumSystem),
                      maximumSystem: file.system(.maximumSystem), evidence: file.word(.evidence, of: PrinterEvidence.self) ?? .guide,
                      settings: file.list(.settings, of: DriverSetting.self), resin: file.decodeIfPresent(ResinRule.self, forKey: .resin),
                      oneSided: file.decodeIfPresent([String: String].self, forKey: .oneSided) ?? [:],
                      twoSided: file.decodeIfPresent([String: String].self, forKey: .twoSided) ?? [:], notes: file.texts(.notes),
                      reportsSupplies: file.decodeIfPresent(Bool.self, forKey: .reportsSupplies), language: file.word(.language, of: DirectLanguage.self))
    }
}

private extension KeyedDecodingContainer {
    /// A macOS version: "15" or "15.4".
    func system(_ key: Key) throws -> String? {
        guard let text = try decodeIfPresent(String.self, forKey: key) else { return nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts.allSatisfy({ Int($0).map { (0...99).contains($0) } == true }) else {
            throw mistake(key, "should be a macOS version like “15” or “15.4”, not “\(text)”")
        }
        return text
    }
}

extension ResinRule {
    enum CodingKeys: String, CodingKey, CaseIterable { case threshold }

    public init(from decoder: Decoder) throws {
        let file = try decoder.properties(CodingKeys.self)
        guard let threshold = try file.whole(.threshold, in: 0...254) else { throw file.mistake(.threshold, "is missing") }
        self.init(threshold: threshold)
    }
}

extension DriverSetting {
    enum CodingKeys: String, CodingKey, CaseIterable { case role, keyword, choices }

    public init(from decoder: Decoder) throws {
        let file = try decoder.properties(CodingKeys.self)
        guard let role = try file.word(.role, of: SettingRole.self) else { throw file.mistake(.role, "is missing") }
        try self.init(role: role, keyword: file.text(.keyword), choices: file.list(.choices, of: DriverChoice.self))
    }
}

extension DriverChoice {
    enum CodingKeys: String, CodingKey, CaseIterable { case id, title, front, back, ink, black, bare, also }

    public init(from decoder: Decoder) throws {
        let file = try decoder.properties(CodingKeys.self)
        let ink = try file.decodeIfPresent(String.self, forKey: .ink)
        if let ink, RGBAColor(hex: ink) == nil { throw file.mistake(.ink, "should be a color like “#C4212F”, not “\(ink)”") }
        try self.init(id: file.text(.id), title: file.text(.title), front: file.words(.front, of: Panel.self), back: file.words(.back, of: Panel.self),
                      black: file.word(.black, of: BlackUse.self), bare: file.words(.bare, of: CoatGap.self),
                      also: file.decodeIfPresent([String: String].self, forKey: .also), ink: ink)
    }
}

extension DirectSupport {
    enum CodingKeys: String, CodingKey, CaseIterable { case driver, dialect, usbProducts, writesStripe, stations, evidence }

    public init(from decoder: Decoder) throws {
        let file = try decoder.properties(CodingKeys.self)
        let products = try file.texts(.usbProducts).map { text in
            guard text.lowercased().hasPrefix("0x"), let product = Int(text.dropFirst(2), radix: 16), (0...0xFFFF).contains(product) else {
                throw file.mistake(.usbProducts, "should be written like “0x4800”, not “\(text)”")
            }
            return product
        }
        try self.init(driver: file.text(.driver), dialect: file.contains(.dialect) ? file.text(.dialect) : nil, usbProducts: products,
                      writesStripe: file.decodeIfPresent(Bool.self, forKey: .writesStripe) ?? false,
                      stations: file.words(.stations, of: ChipStation.self) ?? [], evidence: file.word(.evidence, of: PrinterEvidence.self) ?? .guide)
    }

    public func encode(to encoder: Encoder) throws {
        var file = encoder.container(keyedBy: CodingKeys.self)
        try file.encode(driver, forKey: .driver)
        try file.encodeIfPresent(dialect, forKey: .dialect)
        try file.encode(usbProducts.map { "0x" + String(format: "%04X", $0) }, forKey: .usbProducts)
        try file.encode(writesStripe, forKey: .writesStripe)
        try file.encode(stations, forKey: .stations)
        try file.encode(evidence, forKey: .evidence)
    }
}

extension PrinterModel {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, brand, matches, kind, method, dotsPerInch, sides, sidesVary, cards, margin, driver, evidence, notes, direct
    }

    public init(from decoder: Decoder) throws {
        let file = try decoder.properties(CodingKeys.self)
        let cards = try file.texts(.cards)
        try self.init(id: file.text(.id), name: file.text(.name), matches: file.texts(.matches), kind: file.word(.kind, of: Kind.self) ?? .card,
                      method: file.word(.method, of: Method.self) ?? .dyeSublimation,
                      dotsPerInch: file.number(.dotsPerInch, in: CatalogLimits.dotsPerInch, or: 300), sides: file.whole(.sides, in: 1...2) ?? 1,
                      cards: cards.isEmpty ? ["cr80"] : cards, margin: file.number(.margin, in: CatalogLimits.margin, or: 0),
                      driver: file.decodeIfPresent(String.self, forKey: .driver), evidence: file.word(.evidence, of: PrinterEvidence.self) ?? .guide,
                      notes: file.texts(.notes), sidesVary: file.decodeIfPresent(Bool.self, forKey: .sidesVary) ?? false,
                      brand: file.contains(.brand) ? file.text(.brand) : nil, direct: file.decodeIfPresent(DirectSupport.self, forKey: .direct))
        guard !matches.isEmpty else { throw file.mistake(.matches, "is missing or empty") }
        guard !sidesVary || sides == 1 else { throw file.mistake(.sidesVary, "is for a printer whose “sides” is 1, or left out") }
    }
}
