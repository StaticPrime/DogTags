import CoreGraphics
import Foundation

extension BadgeData {
    /// What a barcode holds for a record: its value with the fields filled in, written the same on every Mac (see
    /// `BadgeDesign.merged(with:)`).
    public func barcodeValue(_ value: String, for record: BadgeRecord, context: ValueContext = ValueContext()) -> String {
        RecordReader(FieldIndex.index(for: fields), record: record, context: context, purpose: .machines).merge(value)
    }
}

extension BadgeData {
    /// A barcode as it's merged for a record: its value filled in, and if it's signed and expires, the person's day for that.
    public func barcode(_ barcode: BarcodeContent, for record: BadgeRecord, context: ValueContext = ValueContext()) -> BarcodeContent {
        barcode.merged(by: RecordReader(FieldIndex.index(for: fields), record: record, context: context, purpose: .machines))
    }
}

extension BarcodeContent {
    /// The barcode with a record's values in it. The reader is one for machines.
    func merged(by reader: RecordReader) -> BarcodeContent {
        var barcode = self
        barcode.value = contact?.merged(by: reader) ?? reader.merge(value)
        // "" for someone without a day, or when the field is gone, so the code can't be mistaken for one that never expires.
        if let expires = signing?.expires { barcode.signing?.expiry = reader.index.index(of: expires).flatMap(reader.day)?.stored ?? "" }
        return barcode
    }
}

/// How a barcode comes out for everyone: who it can't be made for, and whose has the finest bars.
public struct BarcodeReport: Hashable, Sendable {
    /// One person's barcode.
    public struct Finding: Hashable, Sendable {
        public var record: RecordID
        /// The record's name.
        public var title: String
        /// Why there's no barcode for them; "" when there is one.
        public var reason: String
        /// How wide its narrowest bar would print, in millimeters; 0 when there's no barcode.
        public var module: Double
    }

    /// How many records were looked at.
    public private(set) var count = 0
    /// How many have a value the barcode can't hold, or that can't be signed when it's to be, and the first of them.
    public private(set) var failures = 0
    public private(set) var firstFailure: Finding?
    /// How many would print too fine to scan at the usual resolution (`BarcodeFineness.isTooFine`), and the finest of them.
    public private(set) var fine = 0
    public private(set) var finest: Finding?

    /// Looks at every record. For thousands it takes a moment, so it's for work off the main thread: it stops, and is nil, when
    /// `isCancelled` says so.
    public init?(_ barcode: BarcodeContent, size: CGSize, data: BadgeData, context: ValueContext = ValueContext(), keyring: SigningKeyring = .shared,
                 isCancelled: () -> Bool = { false }) {
        let index = FieldIndex.index(for: data.fields)
        /// Many people can share a value, and the day it expires.
        var known: [BarcodeContent: Result<BarcodeFineness, BarcodeError>] = [:]
        for record in data.records {
            if isCancelled() { return nil }
            count += 1
            let barcode = barcode.merged(by: RecordReader(index, record: record, context: context, purpose: .machines))
            let outcome = known[barcode] ?? Result { try barcode.fineness(in: size, dotsPerInch: BarcodeFineness.usualResolution, keyring: keyring) }
                .mapError { $0 as? BarcodeError ?? .tooLong(barcode.symbology) }
            known[barcode] = outcome
            func finding(_ reason: String, _ module: Double) -> Finding {
                Finding(record: record.id, title: data.title(of: record, context: context), reason: reason, module: module)
            }
            switch outcome {
            case let .success(fineness) where fineness.isTooFine:
                fine += 1
                if fineness.moduleWidth < finest?.module ?? .infinity { finest = finding("", fineness.moduleWidth) }
            case .success:
                break
            case let .failure(error):
                failures += 1
                if firstFailure == nil { firstFailure = finding(error.localizedDescription, 0) }
            }
        }
    }
}

extension VisibilityRule {
    /// How many of the records the rule shows its layer for. Nil when `isCancelled` stops it.
    public func count(in data: BadgeData, context: ValueContext = ValueContext(), isCancelled: () -> Bool = { false }) -> Int? {
        let index = FieldIndex.index(for: data.fields)
        var count = 0
        for record in data.records {
            if isCancelled() { return nil }
            if isMet(by: RecordReader(index, record: record, context: context)) { count += 1 }
        }
        return count
    }
}
