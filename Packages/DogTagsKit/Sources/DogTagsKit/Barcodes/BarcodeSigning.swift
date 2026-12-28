import Foundation

extension Symbology {
    /// Whether it has room for a signature, which takes some 130 characters more than the value.
    public var canBeSigned: Bool { isTwoDimensional }
}

extension BarcodeContent {
    /// What the barcode holds: its value, or for one that's signed, the signed text. Whatever encodes a barcode, or says how one will come
    /// out, goes by this, so that a code to be signed is never made without its signature.
    ///
    /// Throws a `BarcodeError` when it can't be signed. A code that expires, in a badge that isn't merged with a record, has no day yet.
    /// It's for the screen, and isn't printed, but a picture of the design can still be copied, or taken from its file. So it's signed for
    /// the first day there is, long past: without one it would be good forever.
    public func encodedValue(with keyring: SigningKeyring = .shared) throws -> String {
        guard let signing else { return value }
        guard symbology.canBeSigned else { throw BarcodeError.cannotSign(.kind(symbology)) }
        guard !value.isEmpty else { throw BarcodeError.empty }
        guard value.utf8.count <= SignedCode.longestValue else { throw BarcodeError.tooLong(symbology) }
        do {
            return try keyring.sign(SignedCode(key: signing.key, value: value, expiry: signing.expires == nil ? nil : signing.expiry ?? SignedCode.firstExpiry))
        } catch BarcodeError.cannotSign(.noKey("")) {
            // The keyring knows a key it hasn't got only by its id.
            throw BarcodeError.cannotSign(.noKey(signing.keyName))
        }
    }

    /// The same for a card that's printed. A code that expires isn't printed without its day: it would be good forever.
    func printedValue(with keyring: SigningKeyring) throws -> String {
        let held = try encodedValue(with: keyring)
        if let signing, signing.expires != nil, signing.expiry == nil { throw BarcodeError.cannotSign(.noExpiry) }
        return held
    }

    /// What a design that isn't merged shows in place of a value with fields in it. A signed one says it's a sample: a number could be
    /// somebody's, and anyone with a picture of the design would have a genuine code for it.
    func standInValue(with keyring: SigningKeyring) throws -> String {
        // As fine as people's own come out, which is a good deal finer than a number's.
        guard signing != nil else { return contact?.standIn ?? BarcodeEncoder.sample(for: symbology) }
        var barcode = self
        barcode.value = "Sample"
        barcode.signing?.expiry = nil
        return try barcode.encodedValue(with: keyring)
    }

    /// The symbol for what the barcode holds.
    func symbol(with keyring: SigningKeyring) throws -> BarcodeSymbol {
        try BarcodeEncoder.encode(encodedValue(with: keyring), as: symbology, correction: correction)
    }
}
