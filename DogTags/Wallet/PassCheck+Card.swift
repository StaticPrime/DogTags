#if DEBUG
import AppKit
import DogTagsKit

// Passes with the badge itself on them.

extension PassCheck {
    /// A badge whose pass shows its card, with nothing over it but the code.
    static func cardDesign(_ change: (inout BadgeDesign) -> Void = { _ in }) -> BadgeDesign {
        var design = design { pass, _ in
            pass.showsCard = true
            pass.title = ""
        }
        change(&design)
        return design
    }

    static func checkCard() async {
        let design = cardDesign(), records = design.data.records, people = PassPeople(BadgeRun(design: design, assets: assets())), face = PassFace(people.pass(for: records[0]))
        check("the band has the name and the next line", face.card?.lines.map(\.words) == ["Ana Silva", "Front Desk"] && face.card?.corner == nil)
        check("the rest is on the back", face.card?.back.map(\.label) == ["Number", "Good until", "Found this phone?"], "\(String(describing: face.card?.back.map(\.label)))")
        let front = face.spoken(for: "Ana Silva", side: .front), older = face.spoken(for: "Ana Silva", side: .older), back = face.spoken(for: "Ana Silva", side: .back)
        check("it's read out", front.hasPrefix("Picture of the front of Ana Silva’s pass. The badge. Name: Ana Silva. Department: Front Desk. QR Code"), front)
        check("so is what older phones show", older.contains("on an older iPhone. Name: Ana Silva") && older.contains("Good until") && !older.contains("The badge"), older)
        check("and the back", back.contains("Good until") && back.contains("Found this phone?"), back)
        check("one without the card is as it was", PassFace(self.design().pass!).card == nil)

        // Only what the pass shows of the badge goes along.
        var two = design
        two.back = CardSide()
        check("a pass with the card on it takes its front along, and nobody's record", two.withOnlyItsPass.front == design.front && two.withOnlyItsPass.back == nil && two.withOnlyItsPass.data.records.isEmpty && two.withOnlyItsPass.size == design.size)
        check("one without takes nothing", self.design().withOnlyItsPass.front.layers.isEmpty)
        var signed = design
        signed.front.layers[3].barcode?.signing = CodeSigning(key: SigningKeyID(rawValue: "front-desk"), keyName: "Front Desk")
        check("a signed code on the card needs the keys", signed.passNeedsKeys && !design.passNeedsKeys)
        signed.pass?.showsCard = false
        check("but not when the pass doesn't show it", !signed.passNeedsKeys)
        // Each file has its own person's card in it.
        let run = BadgeRun(design: design, assets: assets()), exporter = PassExporter(run: run, records: Array(records.prefix(2)), signer: PassSigner(Signer(certificate().issuer))), folder = Support.folder("DTPassCheckCard")
        defer { try? FileManager.default.removeItem(at: folder) }
        let error = await caught { try await exporter.writeFiles(to: folder, progress: WorkProgress(total: 2)) }
        let cards = exporter.files.map { name in (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap(unzip)?["artwork@3x.png"] }
        check("everybody's pass has their own badge on it", error == nil && cards.count == 2 && cards.allSatisfy { $0 != nil } && cards[0] != cards[1], "\(String(describing: error))")
    }

    static func checkCardSheet() async {
        let bench = bench(design()), window = bench.window.window!
        defer { bench.end() }
        let name = "Show the badge itself on it", sides = "Side of the pass", older = "Front on Older iPhones", tip = "For a larger badge, leave the title empty."
        bench.window.dtEditPass(nil)
        guard await wait(until: { has(name, in: window.attachedSheet) }), let sheet = window.attachedSheet else { return check("the badge can be put on the pass", false) }
        check("an ordinary pass says nothing of older phones", has("Back", in: sheet) && !words(in: sheet).contains("iOS 27"))
        await press(name, in: sheet)
        check("with the badge on it, it says which phones show it", await wait(until: { words(in: sheet).contains("iPhones with iOS 27 or later show the front of the badge.") }), words(in: sheet))
        check("and how to have more of it", words(in: sheet).contains(tip))
        check("the picture has the badge", await wait(until: { words(in: sheet).contains("Picture of the front of Ana Silva’s pass. Riverside. The badge.") }), words(in: sheet))
        checkNames("the sheet with the badge on the pass", in: sheet)
        let offered = await choose([older], from: sides, in: sheet)
        let shown = await wait(until: { words(in: sheet).contains("on an older iPhone") })
        check("what older phones show can be seen", shown && offered == ["Front", "Back", older], "\(offered ?? []) \(words(in: sheet))")
        await type("", in: sheet, field: 2)
        check("without a title, there's nothing in the badge's way", await wait(until: { !words(in: sheet).contains(tip) }), words(in: sheet))
        await press(name, in: sheet)
        check("turned off, the picture is of the front again", await wait(until: { has("Back", in: sheet) && words(in: sheet).contains("Picture of the front of Ana Silva’s pass. Name") }), words(in: sheet))
        await press(name, in: sheet)
        _ = await wait(until: { words(in: sheet).contains("iOS 27") })
        enter(sheet)
        check("Return finishes", await wait(until: { window.attachedSheet == nil }))
        await FieldsCheck.endEvent()
        check("the badge remembers it, in one undo step", bench.design.pass?.showsCard == true && bench.undo.undoActionName == "Change Wallet Pass")
    }
}
#endif
