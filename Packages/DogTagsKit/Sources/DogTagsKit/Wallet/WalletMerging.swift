import Foundation

// A pass's words have fields in them: who gives it out, what it is, its title, its entries and what they're called, and its code.

extension WalletPass {
    /// Everything in it that can name fields, a line each: tokens are on one line.
    var allWords: String { ([organization, summary, title] + entries.flatMap { [$0.label, $0.words] } + [code?.words].compactMap(\.self)).joined(separator: "\n") }

    /// Changes all of it.
    mutating func editEachWords(_ edit: (String) -> String) {
        organization = edit(organization)
        summary = edit(summary)
        title = edit(title)
        for index in entries.indices {
            entries[index].label = edit(entries[index].label)
            entries[index].words = edit(entries[index].words)
        }
        if let words = code?.words { code?.words = edit(words) }
    }

    /// The fields it uses without naming them: for the photo, the day it runs out, and the day its signed code does.
    var chosenFields: [FieldID] { [photoField, expiryField, code?.signing?.expires].compactMap(\.self) }

    /// Lets go of a field's pictures, once it has none. The day the pass runs out stays the field's, as a signed code's does, though there's none in
    /// it: without a word, everybody's passes would be good forever.
    mutating func letGo(of field: FieldID) {
        if photoField == field { photoField = nil }
    }
}

extension WalletCode.Kind {
    /// The same kind of barcode on a card.
    public var symbology: Symbology {
        switch self {
        case .qr: .qr
        case .aztec: .aztec
        case .pdf417: .pdf417
        case .code128: .code128
        }
    }
}

extension WalletCode {
    /// The code as a barcode on a card would be, which makes, signs and refuses the same ones.
    public var barcode: BarcodeContent { BarcodeContent(symbology: kind.symbology, value: words, signing: signing) }

    /// What a scanner reads, once it's merged for somebody: the words, or for a code that's signed, the signed text. Throws a `BarcodeError`.
    public func message(with keyring: SigningKeyring = .shared) throws -> String { try barcode.printedValue(with: keyring) }
}

extension RecordMerger {
    /// A pass's words are for people, as the card's text is, and its code for machines.
    func merged(_ pass: WalletPass) -> WalletPass {
        var pass = pass
        pass.organization = text.merge(pass.organization)
        pass.summary = text.merge(pass.summary)
        pass.title = text.merge(pass.title)
        for index in pass.entries.indices {
            pass.entries[index].label = text.merge(pass.entries[index].label)
            pass.entries[index].words = saysNothing(pass.entries[index].words) ? "" : text.merge(pass.entries[index].words)
        }
        if let own = pass.code?.barcode.merged(by: code) {
            pass.code?.words = own.value
            pass.code?.signing = own.signing
        }
        return pass
    }

    /// Whether an entry has nothing of the person's in it, as "Room {Room}" has for somebody with no room. It's left off their pass.
    private func saysNothing(_ words: String) -> Bool {
        let tokens = FieldTokens.tokens(in: words), fields = tokens.compactMap { text.index.index(named: $0.name) }
        return !fields.isEmpty && fields.count == tokens.count && fields.allSatisfy(text.isBlank)
    }
}

// MARK: Where fields are used

extension BadgeDesign {
    /// How the Wallet pass uses a field: in what it says, for its photo, or for the day it or its code runs out.
    public func passUses(of id: FieldID) -> [FieldUse] {
        guard let pass, let name = data.field(id: id)?.name else { return [] }
        return (FieldTokens.names(name, in: pass.allWords) ? [.pass] : []) + (pass.photoField == id ? [.passPhoto] : [])
            + (pass.expiryField == id || pass.code?.signing?.expires == id ? [.passExpiry] : [])
    }
}
