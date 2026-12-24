import Foundation

/// What's known of a printer before its driver is looked at: from its queue, its description or the USB port.
public struct PrinterIdentity: Hashable, Sendable {
    public var manufacturer: String?
    public var model: String?
    /// "usb://IDP/SMART-21%20Printer?serial=…"
    public var address: String?
    public var usbVendor: Int?

    public init(manufacturer: String? = nil, model: String? = nil, address: String? = nil, usbVendor: Int? = nil) {
        self.manufacturer = manufacturer
        self.model = model
        self.address = address
        self.usbVendor = usbVendor
    }

    public init(_ description: PrinterDescription, address: String? = nil) {
        self.init(manufacturer: description.manufacturer, model: description.nickName.isEmpty ? description.modelName : description.nickName, address: address)
    }
}

/// A printer found in the catalog.
public struct CatalogMatch: Hashable, Sendable {
    public var maker: PrinterMaker
    /// Nil when the maker is known but not this model.
    public var model: PrinterModel?
    public var driver: PrinterDriver?

    public init(maker: PrinterMaker, model: PrinterModel? = nil, driver: PrinterDriver? = nil) {
        self.maker = maker
        self.model = model
        self.driver = driver
    }
}

extension PrinterCatalog {
    /// The printer an identity is, or nil when its maker isn't here. The longest matching name wins ("SMART-21S" over "SMART-21"),
    /// and only whole words count: "SMART-21" isn't in "SMART-215". A maker of other printers too is found only with a model,
    /// and a printer sold under another name is found by that one.
    public func match(_ identity: PrinterIdentity) -> CatalogMatch? {
        let address = Self.names(in: identity.address)
        let printer = NameWords([identity.manufacturer, identity.model]), plugged = NameWords([address.maker, address.model])
        func isNamed(_ names: [String]) -> Int {
            names.map(NameWords.init).filter { printer.contains($0) || plugged.contains($0) }.map(\.length).max() ?? 0
        }

        var best: CatalogMatch?, bestLength = 0, maker: PrinterMaker?
        for candidate in makers {
            let isPluggedIn = identity.usbVendor.map(candidate.usbVendors.contains) == true, isMaker = isPluggedIn || isNamed(candidate.matches) > 0
            for model in candidate.models where model.brand.map({ isPluggedIn || isNamed([$0]) > 0 }) ?? isMaker {
                let length = isNamed(model.matches)
                guard length > bestLength else { continue }
                (best, bestLength) = (CatalogMatch(maker: candidate, model: model, driver: candidate.drivers.first { $0.id == model.driver }), length)
            }
            if maker == nil, isMaker, !candidate.alsoMakesOtherPrinters { maker = candidate }
        }
        return best ?? maker.map { CatalogMatch(maker: $0) }
    }

    /// The names in a printer's address: "usb://IDP/SMART-21%20Printer?serial=1" has "IDP" and "SMART-21 Printer".
    static func names(in address: String?) -> (maker: String?, model: String?) {
        guard let address = address?.prefix(NameWords.limit), let scheme = address.range(of: "://") else { return (nil, nil) }
        let rest = address[scheme.upperBound...].prefix { $0 != "?" }
        let parts = rest.split(separator: "/", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
        return (parts.first, parts.dropFirst().first)
    }
}

/// A name as it's compared: its words in lowercase, with spaces, hyphens, underscores and other marks all the same. A plus is
/// part of a word, since makers name printers with it.
struct NameWords: Hashable {
    /// The most of a name that's looked at, in characters.
    static let limit = 500

    let words: [Substring]
    var length: Int { words.reduce(0) { $0 + $1.count } }

    init(_ text: String) {
        words = String(text.prefix(Self.limit)).lowercased().split { !($0.isLetter || $0.isNumber || $0 == "+") }
    }

    init(_ parts: [String?]) { self.init(parts.compactMap { $0 }.joined(separator: " ")) }

    /// Whether another name's words are all here, together and in order.
    func contains(_ other: NameWords) -> Bool {
        let count = other.words.count
        guard count > 0, count <= words.count else { return false }
        return (0...(words.count - count)).contains { words[$0..<($0 + count)].elementsEqual(other.words) }
    }
}
