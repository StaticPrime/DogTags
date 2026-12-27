import Foundation

extension BadgeDesign {
    /// The badge for one person. Tokens in text, barcodes, the magnetic stripe, the smart card and the Wallet pass become the record's values,
    /// placeholders become the record's pictures (one with no picture stays a placeholder), and layers whose rule says so are
    /// hidden. Layers keep their ids, places and order, and the result keeps the fields but no records. Everything that draws a
    /// badge draws this.
    ///
    /// In text, on the card or for a phone to show, dates and numbers are written the way the locale writes them. In barcodes, on
    /// the stripe, and in a smart card's links, sectors and files they're the same on every Mac: a date is "2026-12-24" unless its token
    /// has a format, and formats are in English.
    public func merged(with record: BadgeRecord, context: ValueContext = ValueContext()) -> BadgeDesign {
        let merger = RecordMerger(data, record: record, context: context)
        var design = self
        design.data = BadgeData(fields: data.fields)
        design.front.layers = front.layers.map(merger.merged)
        design.back?.layers = back?.layers.map(merger.merged) ?? []
        design.stripe = stripe.map(merger.merged)
        design.chip = chip.map(merger.merged)
        design.pass = pass.map(merger.merged)
        return design
    }

    /// The fields the design uses, in the fields' order: in its layers' tokens, barcodes, placeholders and rules, on the
    /// magnetic stripe, the smart card and the Wallet pass, for the smart card's number and the pass's photo and last day, and through
    /// computed fields.
    public var usedFields: [DataField] {
        let index = FieldIndex.index(for: data.fields)
        var used = Set<Int>()
        func use(in text: String) { used.formUnion(FieldTokens.tokens(in: text).compactMap { index.index(named: $0.name) }) }
        if let stripe { for track in StripeTrack.allCases { use(in: stripe[track]) } }
        if let chip {
            use(in: chip.allWords)
            if let number = chip.numberField.flatMap(index.index(of:)) { used.insert(number) }
        }
        if let pass {
            use(in: pass.allWords)
            used.formUnion(pass.chosenFields.compactMap(index.index(of:)))
        }
        for layer in front.allLayers + (back?.allLayers ?? []) {
            use(in: layer.content.words ?? "")
            let ids = [layer.placeholder?.field, layer.barcode?.signing?.expires].compactMap(\.self) + (layer.rule?.conditions.map(\.field) ?? [])
                + (layer.rule?.unknownConditions.compactMap(\.field) ?? [])
            used.formUnion(ids.compactMap(index.index(of:)))
        }
        return index.reached(from: Array(used)).sorted().map { data.fields[$0] }
    }

    /// The design with a field renamed everywhere it's named: the field itself, and tokens in text, barcodes, the magnetic
    /// stripe, the smart card, the Wallet pass and computed fields. Unchanged when the name is taken or can't be a field's.
    public func renamingField(_ id: FieldID, to name: String) -> BadgeDesign {
        let name = name.trimmed
        guard let place = data.fields.firstIndex(where: { $0.id == id }), FieldTokens.isValidName(name) else { return self }
        if let taken = data.field(named: name), taken.id != id { return self }
        let old = data.fields[place].name
        var design = self
        design.data.fields[place].name = name
        for index in design.data.fields.indices {
            if case let .combined(text)? = design.data.fields[index].formula {
                design.data.fields[index].formula = .combined(FieldTokens.renaming(old, to: name, in: text))
            }
        }
        design.editEachLayer { layer in
            // A pattern keeps its words while it's a kind that shows none, for when it's one that does again.
            if let words = layer.pattern?.string ?? layer.content.words { layer.content.words = FieldTokens.renaming(old, to: name, in: words) }
        }
        if var stripe = design.stripe {
            for track in StripeTrack.allCases { stripe[track] = FieldTokens.renaming(old, to: name, in: stripe[track]) }
            design.stripe = stripe
        }
        design.chip?.editEachWords { FieldTokens.renaming(old, to: name, in: $0) }
        design.pass?.editEachWords { FieldTokens.renaming(old, to: name, in: $0) }
        return design
    }

    /// The design with a field taken away, its values and pictures with it. Placeholders, rules, the smart card's number and the
    /// Wallet pass's photo let go of it; tokens naming it stay as they were typed. A date counted from it stays empty until it's given another
    /// field, rather than being counted from the day of printing, and a Wallet pass that ran out on it can't be made until then, rather than being
    /// good forever.
    ///
    /// A linked file's column for it is no longer read. When rows find their records by the field, or no other column is
    /// read, there's no refreshing from the file any more, so the link goes.
    public func removingField(_ id: FieldID) -> BadgeDesign {
        guard data.field(id: id) != nil else { return self }
        var design = self
        design.data.fields.removeAll { $0.id == id }
        for index in design.data.records.indices {
            if design.data.records[index].values[id] != nil { design.data.records[index].values[id] = nil }
            if design.data.records[index].pictures[id] != nil { design.data.records[index].pictures[id] = nil }
        }
        if var source = design.data.source {
            let mapped = source.options.columns.count
            source.options.columns.removeAll { $0.field == id }
            var isKey = false
            if case .update(id, _) = source.options.mode { isKey = true }
            let isLast = source.options.columns.isEmpty && mapped > 0
            design.data.source = isKey || isLast ? nil : source
        }
        design.editEachLayer { layer in
            if layer.placeholder?.field == id { layer.placeholder?.field = nil }
            guard var rule = layer.rule, rule.uses(id) else { return }
            rule.remove(id)
            layer.rule = rule.isEmpty ? nil : rule
        }
        design.stopKeepingChipNumber(in: id)
        design.pass?.letGo(of: id)
        return design
    }

    /// Leaves the smart card's number alone, when it went in this field.
    mutating func stopKeepingChipNumber(in id: FieldID) {
        guard chip?.numberField == id else { return }
        chip?.numberField = nil
        if chip?.isEmpty == true { chip = nil }
    }

    /// Changes every layer on both sides, groups and what's in them too.
    private mutating func editEachLayer(_ edit: (inout Layer) -> Void) {
        func editAll(_ layers: inout [Layer]) {
            for index in layers.indices {
                edit(&layers[index])
                guard var group = layers[index].group else { continue }
                editAll(&group.layers)
                layers[index].group = group
            }
        }
        editAll(&front.layers)
        if var side = back {
            editAll(&side.layers)
            back = side
        }
    }
}

/// Merges layers, the magnetic stripe, the smart card and the Wallet pass with one record.
struct RecordMerger {
    let record: BadgeRecord
    /// The values as text shows them, and as barcodes, the stripe, the smart card and a pass's code hold them.
    let text: RecordReader
    let code: RecordReader

    init(_ data: BadgeData, record: BadgeRecord, context: ValueContext) {
        let index = FieldIndex.index(for: data.fields)
        self.record = record
        text = RecordReader(index, record: record, context: context)
        code = RecordReader(index, record: record, context: context, purpose: .machines)
    }

    func merged(_ layer: Layer) -> Layer {
        var layer = layer
        if let rule = layer.rule, !rule.isMet(by: text) { layer.isHidden = true }
        switch layer.content {
        case var .text(content):
            content.string = text.merge(content.string)
            layer.content = .text(content)
        case let .barcode(content):
            layer.content = .barcode(content.merged(by: code))
        case var .pattern(content):
            if content.kind.hasWords { content.string = text.merge(content.string) }
            layer.content = .pattern(content)
        case var .microtext(content):
            content.string = text.merge(content.string)
            layer.content = .microtext(content)
        case let .placeholder(placeholder):
            guard let picture = picture(for: placeholder) else { break }
            layer.content = .image(ImageContent(asset: picture.asset, pixelWidth: picture.pixelWidth, pixelHeight: picture.pixelHeight,
                                                scaling: placeholder.scaling, crop: picture.crop, mask: placeholder.mask,
                                                maskCornerRadius: placeholder.maskCornerRadius, originalName: picture.originalName,
                                                look: placeholder.look))
        case let .group(group):
            layer.content = .group(GroupContent(layers: group.layers.map(merged)))
        case .image, .shape:
            break
        }
        return layer
    }

    func merged(_ stripe: MagneticStripe) -> MagneticStripe {
        var stripe = stripe
        for track in StripeTrack.allCases { stripe[track] = code.merge(stripe[track]) }
        return stripe
    }

    func merged(_ chip: ChipRecipe) -> ChipRecipe {
        var chip = chip
        // Text is for whoever holds the phone, as the card's own is. Links, sectors and files are for machines.
        for index in chip.messages.indices {
            let words = chip.messages[index].words
            chip.messages[index].words = chip.messages[index].kind == .text ? text.merge(words) : code.merge(words, isLink: true)
        }
        for index in chip.sectors.indices { chip.sectors[index].words = code.merge(chip.sectors[index].words) }
        for index in chip.files.indices { chip.files[index].words = code.merge(chip.files[index].words) }
        return chip
    }

    /// The person's picture for a placeholder: none when its field isn't one for pictures (any more).
    private func picture(for placeholder: PlaceholderContent) -> RecordPicture? {
        guard let id = placeholder.field, let field = text.index.index(of: id), text.index.fields[field].kind == .picture else { return nil }
        return record.pictures[id]
    }
}
