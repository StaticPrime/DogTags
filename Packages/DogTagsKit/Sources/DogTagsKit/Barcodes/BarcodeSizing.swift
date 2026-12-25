import CoreGraphics
import Foundation

extension BarcodeContent {
    /// The narrowest bar (or smallest square) that scans dependably once it's printed on a card, in millimeters: three of a
    /// card printer's dots.
    public static let finestModule = 0.25

    /// The width a bar is given when a new barcode is sized, in millimeters: comfortable for any scanner, a phone's too.
    static let usualModule = 0.4

    /// How wide the narrowest bar (or one square) is when the code for `value` fills a frame, in millimeters. The value is the
    /// record's own, with nothing left to fill in, and is signed here if the barcode is. Throws when it can't be encoded.
    public func moduleWidth(for value: String, in size: CGSize, keyring: SigningKeyring = .shared) throws -> Double {
        // Not through the cache the canvas draws from, which thousands of records' codes would push the card's own out of.
        let symbol = try holding(value).symbol(with: keyring)
        return RenderBarcodeLayout(symbol, size: size, showsText: showsText, includesQuietZone: includesQuietZone, captionWidths: [], dots: nil).moduleWidth
    }

    /// A good size for a new barcode of `value`, no larger than `space`, in millimeters. A value that can't be encoded is sized
    /// as its kind's sample, and one to be signed with a key that isn't here has the room a signature takes.
    public func usualSize(for value: String, within space: CGSize, keyring: SigningKeyring = .shared) -> CGSize {
        guard let symbol = (try? holding(value).symbol(with: keyring))
            ?? (try? BarcodeEncoder.encode(sampleOfItsLength(for: value), as: symbology, correction: correction)) else {
            return CGSize(width: min(20, space.width), height: min(20, space.height))
        }
        let zone = includesQuietZone ? symbol.quietZone : .init(all: 0)
        let columns = Double(zone.left + symbol.columns + zone.right)
        guard symbology.isTwoDimensional else {
            // Tall enough to run a scanner across without aiming; shop codes are taller by custom.
            let isRetail = [.ean13, .ean8, .upcA, .upcE].contains(symbology)
            let width = min(max(columns * Self.usualModule, 25).rounded(), space.width)
            return CGSize(width: width, height: min(isRetail ? 16 : 12, space.height))
        }
        let rows = Double(symbol.rows) * symbol.moduleHeight + Double(zone.top + zone.bottom)
        // Small codes are drawn larger than they need, so they can be found with a phone.
        let module = max(Self.usualModule, min(16 / max(columns, rows), 1))
        let fit = min(1, space.width / (columns * module), space.height / (rows * module))
        return CGSize(width: (columns * module * fit * 2).rounded(.down) / 2, height: (rows * module * fit * 2).rounded(.down) / 2)
    }
}

private extension BarcodeContent {
    func holding(_ value: String) -> BarcodeContent {
        var barcode = self
        barcode.value = value
        return barcode
    }

    /// Something to go by where the value itself can't be encoded.
    func sampleOfItsLength(for value: String) -> String {
        let sample = BarcodeEncoder.sample(for: symbology)
        guard signing != nil, symbology.canBeSigned else { return sample }
        let isUsual = !value.isEmpty && value.utf8.count <= SignedCode.longestValue
        return SignedCode.text([UInt8](repeating: 0x5A, count: SignedCode.headerLength) + Array((isUsual ? value : sample).utf8),
                               signature: [UInt8](repeating: 0x5A, count: SignedCode.signatureLength))
    }
}

extension BadgeData {
    /// What a new barcode of a kind holds: the badge's ID or serial number, when that kind can encode everyone's; otherwise the
    /// kind's sample.
    public func usualBarcodeValue(for symbology: Symbology, context: ValueContext = ValueContext()) -> String {
        for field in numberFields where suits(field, symbology) { return FieldTokens.token(for: field) }
        return BarcodeEncoder.sample(for: symbology)
    }

    /// The field for the day a badge expires, going by its name; nil when there's none, or it isn't a date.
    public var usualExpiryField: FieldID? { fields.first { $0.isDate && FieldNames.role(of: $0.name) == .expiryDate }?.id }

    /// The fields for numbers people are known by, serial numbers first.
    var numberFields: [DataField] {
        fields.filter { $0.kind == .serial } + fields.filter { ($0.kind == .text || $0.kind == .number) && FieldNames.role(of: $0.name)?.isNumber == true }
    }

    /// Whether a kind of barcode can hold a field's values, going by the first records, or with none, by what the field gives.
    private func suits(_ field: DataField, _ symbology: Symbology) -> Bool {
        var values = Array(records.lazy.map { $0[field.id] }.filter { !$0.isEmpty }.prefix(50))
        if values.isEmpty {
            // With nothing to go by, only the kinds that take any text will do for a typed number.
            guard let serial = field.serial else { return [.qr, .dataMatrix, .aztec, .pdf417, .code128].contains(symbology) }
            values = [serial.text(for: serial.next)]
        }
        return values.allSatisfy { (try? BarcodeEncoder.encode($0, as: symbology)) != nil }
    }
}

extension FieldNames.Role {
    /// Whether it's a number a person is known by.
    var isNumber: Bool { [.id, .employeeID, .badgeID, .memberID, .studentID].contains(self) }
}
