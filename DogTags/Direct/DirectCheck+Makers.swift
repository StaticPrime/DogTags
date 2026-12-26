#if DEBUG
import AppKit
import DogTagsKit

// The part of `DirectCheck` that prints batches with DogTags' real drivers, a model for each way printers are spoken to. The printers are
// stand-ins: they answer the driver's questions with invented answers, and keep the jobs, which are read back and compared, person by
// person, with what `CardComposer` drew for them. And one person's magnetic stripe never gets on another's card.

extension DirectCheck {
    /// A printer of a real maker's, as a stand-in plays it.
    struct RealModel {
        let maker: PrinterMaker, model: PrinterModel, profile: PrinterProfile, driver: any DirectDriver, tongue: RealTongue
        /// How many dots up a job puts the picture, for a head that isn't at the usual place. The jobs' reader doesn't know of it.
        var shift = 0
        /// How far off a dye's ink can come back, for printers that take fewer shades than there are.
        var slack: Int
        /// Whether it takes a picture for its clear coat.
        var shapesCoat = false
        var name: String { maker.title(of: model) }

        func printer(_ way: DirectPrinter.Way = .usb(9), id: String = "one") -> DirectPrinter { DirectPrinter(id: "\(model.id):\(id)", name: name, profile: profile, way: way) }
    }

    static func realModel(_ makerID: String, _ id: String) -> RealModel? {
        guard let maker = PrinterCatalog.standard.makers.first(where: { $0.id == makerID }), let model = maker.models.first(where: { $0.id == id }),
              let profile = PrinterProfile.direct(model, of: maker), let driver = profile.directDriver, let language = profile.match?.driver?.language else {
            check("\(id): has a driver", false)
            return nil
        }
        switch language {
        case .magicard:
            // The newest ones aren't asked anything. The others say here that their head is 3 dots from the usual place.
            let isNewest = model.direct?.dialect == "360"
            check("\(id): only the older ones are asked", driver.questions.isEmpty == isNewest)
            return RealModel(maker: maker, model: model, profile: profile, driver: driver, tongue: RealTongue(answers: Dictionary(uniqueKeysWithValues: driver.questions.map { ($0, magicardAnswer()) }), ejecting: driver.ejecting, language: language),
                             shift: isNewest ? 0 : 3, slack: isNewest ? 0 : 4)
        case .evolis:
            return RealModel(maker: maker, model: model, profile: profile, driver: driver, tongue: RealTongue(answers: evolisAnswers(driver, ribbon: profile.setting(.ribbon)?.choices.first?.id ?? ""), ejecting: driver.ejecting, language: language),
                             slack: 2, shapesCoat: true)
        }
    }

    /// What an Enduro or Rio Pro could say of itself, with invented numbers: its head 3 dots from the usual place, and 187 cards left.
    private static func magicardAnswer(error: Int = 0) -> Data {
        Data("\u{1}STA$$22:Acme:0:N1:N2:N3:2.13:3-50:0:1204:1204:4816:3:12:12:500:47:50:50:\(error):0:TAG:250:63:LC1/x:1:2:3:0:0:0:0:0:0:0,\u{3}".utf8)
    }

    /// The same for an Evolis, one answer to each question it knows. The cards left are asked for with a small L or a capital i.
    private static func evolisAnswers(_ driver: any DirectDriver, ribbon: String, last: String = "OK") -> [Data: Data] {
        let said = ["Rlr": last, "Rr": ribbon, "Rcr": "OK", "Rco;l": "57", "Rco;I": "57", "Rfv": "B12.34"]
        return Dictionary(uniqueKeysWithValues: driver.questions.map { ($0, Data(((said[String(decoding: $0.dropFirst().dropLast(), as: UTF8.self)] ?? "OK") + "\r").utf8)) })
    }

    // MARK: Whole batches

    static func checkMagicard() async {
        for id in ["enduro", "rio-pro", "magicard-600"] {
            guard let real = realModel("magicard", id) else { continue }
            await checkBatches(real)
            if !real.driver.questions.isEmpty { await checkErrorNumber(real) }
        }
    }

    static func checkEvolis() async {
        for id in ["quantum", "tattoo", "dualys", "dualys-3"] {
            guard let real = realModel("evolis", id) else { continue }
            await checkBatches(real)
        }
        if let real = realModel("evolis", "tattoo") { await checkOldError(real) }
    }

    /// Two sides at once, and a side at a time, on whichever of them the model does.
    private static func checkBatches(_ real: RealModel) async {
        let name = real.name, model = real.model, writes = model.direct?.writesStripe == true
        DirectStripes.forget()
        let bench = Bench(DirectSamples.badge(people: 3), on: [real.printer()], speaking: real.tongue)
        defer { bench.close() }
        let records = bench.document.design.data.records

        // What the sheet says of it.
        check("\(name): opens", await bench.open())
        check("\(name): nobody has tried it", await bench.says("DogTags’ own driver for the \(model.name) hasn’t been tried on a real one yet."), bench.words)
        let ribbon = real.profile.setting(.ribbon)?.choices.first?.title ?? ""
        check("\(name): how it is", await bench.says(real.driver.questions.isEmpty ? "DogTags can’t ask this model how it is." : "Ready"), bench.words)
        if !real.driver.questions.isEmpty { check("\(name): what's on its ribbon", await bench.says(real.tongue.language == .magicard ? "Color, black and clear coat (YMCKO), enough for about 187 cards" : "\(ribbon), enough for about 57 cards"), bench.words) }
        guard let sheet = bench.flow?.model else { return check("\(name): has a model", false) }
        // The mark on the front is for a clear coat in its shape.
        let hasCoat = real.profile.setting(.ribbon)?.choices.first?.front?.contains(.overlay) == true
        let isShaped = sheet.card.advice.contains { $0.contains("The clear coat goes only where “Mark” marks it.") }, isLeftOut = sheet.card.advice.contains { $0.contains("Mark") } && !isShaped
        check("\(name): what it says of the clear coat's shape", isShaped == (real.shapesCoat && hasCoat) && isLeftOut != isShaped, "\(sheet.card.advice)")
        check("\(name): and what's said elsewhere", DirectPanels.makers(for: .overlayMask).contains(real.maker.name) == real.shapesCoat && DirectPanels.makers(for: .uv).isEmpty && DirectPanels.makers(for: .metallic).isEmpty)
        check("\(name): the stripe is its to write or not", sheet.card.writesStripe == writes)
        check("\(name): it's asked whether it turns cards only when it may or may not", sheet.card.asksAboutTurning == model.sidesVary)

        var printed = 0
        if model.sidesVary || model.sides > 1 {
            if model.sidesVary { sheet.card.turnsCards = true }
            let choices = PrinterChoices(turnsCards: model.sidesVary ? true : nil)
            check("\(name): both sides together", sheet.passes == [[.front, .back]], "\(sheet.passes)")
            check("\(name): two sides: it prints", await all(bench.print(), bench.isOver(), bench.printer.jobCount == 3), bench.words)
            check("\(name): two sides: each job has both", bench.printer.jobs.allSatisfy { $0.sides.map(\.side) == [.front, .back] && $0.copies == 1 })
            await compare("\(name): two sides", real, bench.printer.jobs, of: bench, records, SideKind.allCases, choices)
            check("\(name): two sides: the stripes are theirs", stripes(bench) == (writes ? [1, 2, 3] : [0, 0, 0]), "\(bench.printer.jobs.map(\.tracks))")
            printed += 1
            bench.printer.forget()
            if model.sidesVary { check("\(name): opens again", await bench.open()) }
        }
        if model.sidesVary || model.sides == 1 {
            // A side at a time, and the stripe with the fronts, since it's on the back.
            if model.sidesVary { bench.flow?.model.card.turnsCards = false }
            let choices = PrinterChoices(turnsCards: model.sidesVary ? false : nil)
            check("\(name): the fronts and then the backs", bench.flow?.model.passes == [[.front], [.back]])
            check("\(name): by hand: the fronts", await all(bench.print(), bench.says("Turn the Cards Over"), bench.printer.jobCount == 3), bench.words)
            await compare("\(name): fronts", real, bench.printer.jobs, of: bench, records, [.front], choices)
            check("\(name): fronts: with their stripes", stripes(bench) == (writes ? [1, 2, 3] : [0, 0, 0]), "\(bench.printer.jobs.map(\.tracks))")
            bench.printer.forget()
            check("\(name): by hand: the backs", await all(bench.press("Print Backs"), bench.isOver(), bench.printer.jobCount == 3), bench.words)
            await compare("\(name): backs", real, bench.printer.jobs, of: bench, records.reversed(), [.back], choices)
            check("\(name): backs: nothing on the stripe", bench.printer.jobs.allSatisfy(\.tracks.isEmpty))
            printed += 1
        }
        check("\(name): it's all in the history", bench.history.count == printed && bench.history.allSatisfy { $0.records.count == 3 && $0.sides == [.front, .back] }, "\(bench.history)")

        // Copies are cards of their own, one after another.
        bench.printer.forget()
        check("\(name): copies: opens", await bench.open())
        bench.flow?.model.sides = .front
        bench.flow?.model.copies = 2
        check("\(name): copies: each is a job of one", await all(bench.print(), bench.isOver(), bench.printer.jobs.map(\.copies) == [1, 1, 1, 1, 1, 1]), "\(bench.printer.jobs.map(\.copies))")
        check("\(name): copies: person by person", !writes || stripes(bench) == [1, 1, 2, 2, 3, 3], "\(stripes(bench))")
    }

    /// An error number nobody knows the meaning of holds nothing up, and where the head sits is still believed.
    private static func checkErrorNumber(_ real: RealModel) async {
        let pace = DirectPrinting.pace
        defer { DirectPrinting.pace = pace }
        (DirectPrinting.pace.busy, DirectPrinting.pace.stopped) = (.seconds(200), .seconds(200))
        var tongue = real.tongue
        for question in tongue.answers.keys { tongue.answers[question] = magicardAnswer(error: 5) }
        let bench = Bench(DirectSamples.badge(people: 3), on: [real.printer()], speaking: tongue), name = "\(real.name): an error's number"
        bench.printer.pace = .milliseconds(300)
        check("\(name): it opens", await bench.open())
        bench.flow?.model.sides = .front
        check("\(name): it's said that it doesn't say", await all(bench.print(), bench.says(DirectProgressSheet.silence(ofOneThatAnswers: false))), bench.words)
        check("\(name): the cards go all the same", await all(wait { bench.printer.jobCount == 3 }, bench.isOver()), "\(bench.printer.jobCount)")
        await compare(name, real, bench.printer.jobs, of: bench, bench.document.design.data.records, [.front], PrinterChoices())
        bench.close()
    }

    /// An Evolis says how its last command went, so what was put right can still be in its answer. Anybody can go on past it, at once.
    private static func checkOldError(_ real: RealModel) async {
        var tongue = real.tongue
        tongue.answers = evolisAnswers(real.driver, ribbon: "ymcko", last: "ERR_MAGN")
        let bench = Bench(DirectSamples.badge(people: 2), on: [real.printer()], speaking: tongue), name = "\(real.name): an old error"
        let goingOn = DirectPrinting.pace.goingOn
        DirectPrinting.pace.goingOn = .seconds(200)
        defer { DirectPrinting.pace.goingOn = goingOn }
        check("\(name): it opens", await bench.open())
        bench.flow?.model.sides = .front
        check("\(name): it's said", await all(bench.print(), bench.says("The magnetic stripe couldn’t be written.")), bench.words)
        check("\(name): it can go on past it", await all(bench.press("Go On Anyway"), wait { bench.printer.jobCount == 1 }))
        check("\(name): and again", await all(bench.press("Go On Anyway"), wait { bench.printer.jobCount == 2 }))
        check("\(name): and needn't wait at the end", await all(bench.press("Don’t Wait"), bench.says("Look at"), bench.press("OK"), bench.isOver()), bench.words)
        bench.close()
    }

    // MARK: Comparing

    /// Whose numbers the stripes have, where both tracks are that person's; 0 for one with nothing.
    private static func stripes(_ bench: Bench) -> [Int] {
        bench.printer.jobs.map { job in
            guard let text = job.tracks[.two], let number = Int(text), job.tracks[.one]?.uppercased() == "CARD \(text)" else { return 0 }
            return number
        }
    }

    /// Whether each job's sides are the very dots `CardComposer` drew for each of these people, and nobody else's.
    static func compare(_ name: String, _ real: RealModel, _ jobs: [JobReading], of desk: Desk, _ records: [BadgeRecord], _ sides: [SideKind], _ choices: PrinterChoices) async {
        let run = BadgeRun(design: desk.document.design, assets: AssetStore()), (shift, slack, shapesCoat) = (real.shift, real.slack, real.shapesCoat)
        guard let maker = try? DirectCardMaker(run: run, profile: real.profile, driver: real.driver, choices: choices), let plan = maker.plan(for: sides), jobs.count == records.count else {
            return check("\(name): can be compared", false, "\(jobs.count) jobs")
        }
        for (place, (record, job)) in zip(records, jobs).enumerated() {
            // For the reader, a picture that's up to the card's edges is past one of them when it's moved.
            let problems = job.problems.filter { shift == 0 || $0 != "ink past the card’s edge" }
            check("\(name) \(place + 1): is whole", problems.isEmpty && job.sides.count == sides.count, "\(problems)")
            let other = records[(place + 1) % records.count]
            for (side, got) in zip(sides, job.sides) {
                let (own, others) = await Task.detached { () -> (String?, String?) in
                    func difference(from record: BadgeRecord) -> String? {
                        guard let panels = CardComposer.panels(side, of: run.badge(for: record), assets: run.assets, plan: plan, raster: maker.raster, bleed: run.design.margins.bleed) else { return "no panels" }
                        return different(got, panels, shift: shift, slack: slack, shapesCoat: shapesCoat)
                    }
                    return (difference(from: record), difference(from: other))
                }.value
                check("\(name) \(place + 1): the \(side.rawValue) is what was drawn for them", own == nil, own ?? "")
                check("\(name) \(place + 1): the \(side.rawValue) is nobody else's", others != nil)
                let bare = bareCorners(got, shift: shift)
                check("\(name) \(place + 1): the \(side.rawValue)'s background runs off every corner", bare.isEmpty, "bare at \(bare)")
            }
        }
    }

    /// What's different between a side as its job prints it and the panels it was made from; nil when nothing is. Under black resin a driver can
    /// leave out dyes.
    nonisolated private static func different(_ got: JobReading.Side, _ panels: CardPanels, shift: Int, slack: Int, shapesCoat: Bool) -> String? {
        let width = panels.color.width, height = panels.color.height, bare = [UInt8](repeating: 0, count: width * height), up = shift * width
        guard let dyes = PanelDots.dyes(of: panels.color), width > height else { return "no panels" }
        for dots in [got.yellow, got.magenta, got.cyan, got.resinBlack, got.overlay].compactMap(\.self) where dots.width != width || dots.height != height {
            return "\(dots.width) by \(dots.height) dots, not \(width) by \(height)"
        }
        let black = panels.others[.resinBlack].flatMap(PanelDots.init)?.values ?? bare, gotBlack = got.resinBlack?.values ?? bare
        var ink = 0, difference: String?
        func place(_ index: Int) -> String { "\(index % width), \(index / width)" }
        // Straight through memory: there are millions of dots, and this isn't optimized.
        black.withUnsafeBufferPointer { black in
            gotBlack.withUnsafeBufferPointer { gotBlack in
                for index in up..<width * height where (black[index] >= 128) != (gotBlack[index - up] >= 128) {
                    difference = "black at \(place(index))"
                    return
                }
                // A one-color ribbon has no dyes.
                let pairs = got.yellow == nil && got.magenta == nil && got.cyan == nil && !black.allSatisfy({ $0 == 0 }) ? [] : [("yellow", dyes.yellow, got.yellow), ("magenta", dyes.magenta, got.magenta), ("cyan", dyes.cyan, got.cyan)]
                ink = black.count { $0 >= 128 }
                for (name, want, print) in pairs {
                    want.values.withUnsafeBufferPointer { want in
                        (print?.values ?? bare).withUnsafeBufferPointer { print in
                            for index in up..<width * height where black[index] < 128 {
                                if want[index] > 0 { ink += 1 }
                                if abs(Int(want[index]) - Int(print[index - up])) > slack {
                                    difference = "\(name) at \(place(index)): \(print[index - up]) for \(want[index])"
                                    return
                                }
                            }
                        }
                    }
                    if difference != nil { return }
                }
            }
        }
        if difference == nil, shapesCoat, let coat = got.overlay, !coat.isEmpty, let art = panels.others[.overlay].flatMap(PanelDots.init), art.bits != coat.bits { return "the clear coat isn't as it's drawn" }
        return difference ?? (ink > 1000 ? nil : "hardly anything prints")
    }

    // MARK: One person's stripe on another's card

    static func checkStripes() async {
        guard let real = realModel("evolis", "quantum"), let forgetful = realModel("magicard", "enduro") else { return }
        check("stripes: which drivers keep them", real.driver.keepsTracks && !forgetful.driver.keepsTracks)
        DirectStripes.forget()
        // Everybody has a number, and only some have a pass.
        func badge(_ passes: [String], number: String = "{Number}") -> BadgeDesign {
            var design = DirectSamples.badge(people: passes.count)
            let pass = DataField(name: "Pass")
            design.data.fields.append(pass)
            for (index, text) in passes.enumerated() { design.data.records[index].values[pass.id] = text }
            design.stripe = MagneticStripe(track1: number, track2: "{Pass}")
            return design
        }
        /// The tracks each job writes, by number, with their text.
        func written(_ bench: Bench) -> [[Int: String]] { bench.printer.jobs.map { Dictionary(uniqueKeysWithValues: $0.tracks.map { ($0.key.rawValue, $0.value) }) } }
        /// Presses Print, and Print Anyway: somebody with a blank track is asked about as any other problem is, before the stripes are.
        func printAnyway(_ bench: Bench) async -> Bool { await all(bench.print(), bench.press("Print Anyway")) }
        func open(_ bench: Bench, for place: Int) async -> Bool {
            bench.printer.forget()
            bench.window.controller.selectRecords([bench.document.design.data.records[place].id])
            let isOpen = await bench.open()
            bench.flow?.model.choice = .selected
            return isOpen
        }

        // Two have nothing on track 2.
        let printer = real.printer()
        var bench = Bench(badge(["1001", "", "1003", "", "1005"]), on: [printer], speaking: real.tongue)
        check("mixed: it opens", await bench.open())
        bench.flow?.model.card.turnsCards = true
        let warning = "\(PrintBench.name(1)) and \(PrintBench.name(3)) have nothing on track 2."
        check("mixed: it's said before anything goes, with who and what", await all(printAnyway(bench), bench.says("2 of these 5 cards can’t print with the others.", warning, "Print the Other 3")), bench.words)
        check("mixed: nothing has gone", bench.printer.jobCount == 0)
        check("mixed: Cancel goes back", await all(bench.press("Cancel"), bench.says("Badges", "Copies"), bench.printer.jobCount == 0), bench.words)
        check("mixed: the others print", await all(printAnyway(bench), bench.press("Print the Other 3"), bench.isOver()), bench.words)
        check("mixed: only they do, each with their own", written(bench) == [[1: "0001", 2: "1001"], [1: "0003", 2: "1003"], [1: "0005", 2: "1005"]], "\(written(bench))")
        check("mixed: the two aren't in the history", bench.history.count == 1 && bench.history[0].records.map(\.name) == [0, 2, 4].map(PrintBench.name), "\(bench.history)")

        // The two by themselves: the printer may still have a track 2.
        bench.printer.forget()
        _ = await bench.open()
        bench.flow?.model.choice = .unprinted
        let off = "I’ve Turned It Off and On"
        check("after it: it has to be turned off and on first", await all(printAnyway(bench), bench.says("Turn the printer off and on first.", "An earlier print wrote track 2 of the magnetic stripe", off)), bench.words)
        check("after it: Return doesn't say it has been", bench.sheet?.defaultButtonCell == nil, "\(bench.sheet?.defaultButtonCell?.title ?? "")")
        check("after it: Cancel goes back", await all(bench.press("Cancel"), bench.says("Badges", "Copies"), bench.printer.jobCount == 0), bench.words)
        check("after it: it isn't taken as done", await all(printAnyway(bench), bench.says(off), bench.printer.jobCount == 0))
        check("after it: they print once it's done", await all(bench.press(off), bench.isOver()), bench.words)
        check("after it: with track 1 alone", written(bench) == [[1: "0002"], [1: "0004"]], "\(written(bench))")

        // The same tracks again are nothing to ask about, and neither are more.
        check("the same tracks: not asked again", await all(open(bench, for: 1), printAnyway(bench), bench.isOver(), written(bench) == [[1: "0002"]]), bench.words)
        check("more tracks: not asked", await all(open(bench, for: 0), bench.print(), bench.isOver(), written(bench) == [[1: "0001", 2: "1001"]]), bench.words)

        // With no stripe at all the printer isn't told to write, whatever's in it, and nobody is held back.
        bench.printer.forget()
        _ = await bench.open()
        bench.flow?.model.choice = .all
        bench.flow?.model.writesStripe = false
        check("no stripe: nothing's asked about it, and everybody prints", await all(printAnyway(bench), bench.isOver(), bench.printer.jobCount == 5), bench.words)
        check("no stripe: nothing's written", written(bench).allSatisfy(\.isEmpty) && bench.printer.jobs.allSatisfy { !$0.commands.contains("Smw") }, "\(written(bench))")
        bench.printer.forget()
        _ = await bench.open()
        bench.flow?.model.choice = .all
        bench.flow?.model.writesStripe = true
        bench.flow?.model.sides = .back
        check("only the backs: the same", await all(printAnyway(bench), bench.isOver(), bench.printer.jobCount == 5, written(bench).allSatisfy(\.isEmpty)), bench.words)

        // The same printer, found as one of macOS's, is asked about too. Another that's plugged in beside it isn't.
        let queued = real.printer(.queue("Quantum"), id: "queue"), beside = real.printer(.usb(10), id: "two")
        check("found another way: it's the same printer", DirectStripes.leftOut(by: [.one], in: queued, among: [printer, queued]) == [.two])
        check("beside it: it's another", DirectStripes.leftOut(by: [.one], in: beside, among: [printer, beside]).isEmpty)
        // The printer has been on ever since, whether or not DogTags was closed meanwhile.
        let kept = UserDefaults(suiteName: "DTDirectCheck")?.data(forKey: "TracksSentToPrinters").flatMap { try? JSONDecoder().decode(SentTracks.self, from: $0) }
        check("DogTags opened again: it's still known", kept == DirectStripes.sent && kept?.leftOut(by: [.one], in: printer.id, model: "evolis/quantum") == [.two])
        check("moved to another port: it can be the same", DirectStripes.leftOut(by: [.one], in: beside, among: [beside]) == [.two])
        bench.close()

        // Turned over by hand: they're held back from both sides.
        DirectStripes.forget()
        bench = Bench(badge(["1001", "", "1003"]), on: [printer], speaking: real.tongue)
        _ = await bench.open()
        bench.flow?.model.card.turnsCards = false
        check("by hand: one is held back", await all(printAnyway(bench), bench.says("1 of these 3 cards can’t print with the others.", "\(PrintBench.name(1)) has nothing on track 2."), bench.press("Print the Other 2")), bench.words)
        check("by hand: the fronts, with their stripes", await all(bench.says("Turn the Cards Over"), written(bench) == [[1: "0001", 2: "1001"], [1: "0003", 2: "1003"]]), "\(written(bench))")
        check("by hand: and the same two backs", await all(bench.press("Print Backs"), bench.isOver(), bench.printer.jobCount == 4, bench.history.last?.records.count == 2, bench.history.last?.sides == [.front, .back]), "\(bench.history)")
        bench.close()

        // Nobody has everything.
        DirectStripes.forget()
        var apart = badge(["", "1002"])
        apart.data.records[1].values[apart.data.fields.first { $0.name == "Number" }!.id] = ""
        bench = Bench(apart, on: [printer], speaking: real.tongue)
        _ = await bench.open()
        _ = await printAnyway(bench)
        check("nobody has them all: none print", await all(bench.says("These cards can’t print together.", "\(PrintBench.name(0)) has nothing on track 2.", "\(PrintBench.name(1)) has nothing on track 1."), bench.press("OK"), bench.says("Badges", "Copies")), bench.words)
        check("nobody has them all: nothing went", bench.printer.jobCount == 0)
        bench.close()

        // One whose stripe can't be written has none, so it's held back as well.
        bench = Bench(badge(["1001", "no", "1003"]), on: [printer], speaking: real.tongue)
        _ = await bench.open()
        bench.flow?.model.sides = .front
        _ = await printAnyway(bench)
        check("can't be written: held back", await all(bench.says("\(PrintBench.name(1)) has nothing on tracks 1 and 2."), bench.press("Print the Other 2"), bench.isOver(), bench.printer.jobCount == 2), bench.words)
        bench.close()

        // Neither can one with a mark in it that the driver needs for itself. It's said with everybody's problems, before the first card.
        DirectStripes.forget()
        var marked = badge(["1001", "1002", "1003"])
        marked.stripe = MagneticStripe(track1: "{Job Title}", track2: "{Pass}")
        marked.data.records[1].values[marked.data.fields.first { $0.name == "Job Title" }!.id] = "NURSE; NIGHTS"
        bench = Bench(marked, on: [printer], speaking: real.tongue)
        _ = await bench.open()
        bench.flow?.model.sides = .front
        check("a mark it can't be sent: it's said, with who", await all(bench.print(), bench.says("\(PrintBench.name(1))’s magnetic stripe can’t be written by this printer.", "“;”"), bench.printer.jobCount == 0), bench.words)
        check("a mark it can't be sent: that card is held back", await all(bench.press("Print Anyway"), bench.says("\(PrintBench.name(1)) has nothing on tracks 1 and 2."), bench.press("Print the Other 2"), bench.isOver(), bench.printer.jobCount == 2), bench.words)
        bench.close()

        // One whose job always has all its tracks needs none of it.
        bench = Bench(badge(["1001", "", "1003"]), on: [forgetful.printer()], speaking: forgetful.tongue)
        _ = await bench.open()
        bench.flow?.model.sides = .front
        check("a printer that forgets: everybody prints", await all(printAnyway(bench), bench.isOver()), bench.words)
        check("a printer that forgets: each with their own", written(bench) == [[1: "0001", 2: "1001"], [1: "0002"], [1: "0003", 2: "1003"]], "\(written(bench))")
        bench.close()

        // The last guard: a card with other tracks than the rest isn't made at all.
        let run = BadgeRun(design: badge(["1001", ""]), assets: AssetStore()), people = run.design.data.records
        var maker = try? DirectCardMaker(run: run, profile: real.profile, driver: real.driver, choices: PrinterChoices(), tracks: [.one, .two])
        maker?.sharedTracks = [.one, .two]
        check("the last guard: the others are made", (try? maker?.job(for: people[0], sides: [.front])) != nil)
        check("the last guard: one with fewer isn't", { do { _ = try maker?.job(for: people[1], sides: [.front]); return false } catch { return true } }())
        check("the last guard: a side that writes nothing is", (try? maker?.job(for: people[1], sides: [.back])) != nil)
        DirectStripes.forget()
    }
}
#endif
