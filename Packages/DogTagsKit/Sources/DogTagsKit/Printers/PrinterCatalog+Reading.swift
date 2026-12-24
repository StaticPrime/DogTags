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
    // PLACEHOLDER (catalog worker)
    /// The catalog that comes with DogTags.
    public static let standard = PrinterCatalog(makers: [])

    // PLACEHOLDER (catalog worker)
    /// The printer an identity is, or nil when its maker isn't here. The longest matching name wins ("SMART-21S" over "SMART-21").
    public func match(_ identity: PrinterIdentity) -> CatalogMatch? { nil }
}
