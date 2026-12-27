import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DogTagsKit

/// Badge files that are damaged, or made to take long or a lot of memory, as Finder meets them just by showing a folder.
struct BadgePreviewHostileTests {
    /// A badge file with this as its design.
    static func file(_ json: String, _ more: [(String, Data)] = []) throws -> Data {
        try FormatTestFile.archive([("badge.json", Data(json.utf8))] + more)
    }

    static let green = FormatTestFile.picture(width: 512, height: 323, red: 0, green: 0.8, blue: 0)

    /// A PNG that says it's this large, black and white, with these packed rows in it.
    static func png(width: UInt32, height: UInt32, rows: Data) -> Data {
        func bytes(_ number: UInt32) -> Data { withUnsafeBytes(of: number.bigEndian) { Data($0) } }
        func chunk(_ name: String, _ contents: Data) -> Data {
            let named = Data(name.utf8) + contents
            return bytes(UInt32(contents.count)) + named + bytes(ZipCRC32.checksum(named))
        }
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + chunk("IHDR", bytes(width) + bytes(height) + Data([1, 0, 0, 0, 0]))
            + chunk("IDAT", rows) + chunk("IEND", Data())
    }

    /// A black PNG that has every row it says: small as a file, whatever its size.
    static func blackPNG(edge: Int) throws -> Data {
        let count = (edge / 8 + 1) * edge
        let sum = UInt32(count % 65_521) << 16 | 1
        return png(width: UInt32(edge), height: UInt32(edge), rows: Data([0x78, 0x01]) + (try #require(ZipDeflate.compress(Data(count: count)))) + withUnsafeBytes(of: sum.bigEndian) { Data($0) })
    }

    // MARK: Damage

    @Test func whatIsntABadgeHasNoPicture() throws {
        for data in [Data(), Data("PK".utf8), Data(repeating: 0, count: 5000), try Self.file("{\"hello\":1}"), try Self.file("[]"), try Self.file("{\"formatVersion\":\"six\"}"),
                     try FormatTestFile.archive([("preview.png", Self.green)])] {
            #expect(BadgePreview.icon(of: data, maxPixelSize: 128) == nil)
            #expect(BadgePreview.sides(of: data) == nil)
        }
    }

    @Test func damageIsHarmless() throws {
        let (design, assets) = FormatTestFile.sample()
        let whole = try BadgeFile.write(design, assets: assets)
        var random = ZipTestRandom(seed: 61)
        for round in 0..<150 {
            var file = whole
            for _ in 0..<(1 + random.below(12)) { file[random.below(file.count)] = UInt8(random.below(256)) }
            if round % 5 == 0 { file = file.prefix(random.below(file.count)) }
            for picture in [BadgePreview.icon(of: file, maxPixelSize: 40), BadgePreview.icon(of: file, maxPixelSize: 600)] {
                if let picture { #expect(max(picture.width, picture.height) <= 600) }
            }
        }
    }

    @Test func aFileCutShortStillHasItsCard() throws {
        // Without its list of entries, the design is found from the front of the file.
        let whole = try BadgeFile.write(BadgePreviewTests.card(), assets: AssetStore())
        let cut = whole.prefix(try #require(ZipTestArchive.centralDirectoryOffset(in: whole)))
        #expect(BadgePreview.icon(of: cut, maxPixelSize: 128) != nil)
    }

    // MARK: Too much

    @Test func aDesignOfTooMuchIsNotTakenApart() throws {
        let layers = String(repeating: "0,", count: PreviewLimits.designValues + 10) + "0"
        #expect(!PreviewFile.isModest(Data("[\(layers)]".utf8)))
        #expect(!PreviewFile.isModest(Data(String(repeating: "[", count: 200).utf8)))
        // What's written in a string is only a string.
        #expect(PreviewFile.isModest(Data("{\"a\":\"\\\"\(String(repeating: "[,", count: PreviewLimits.designValues))\"}".utf8)))
        #expect(PreviewFile(try Self.file("{\"formatVersion\":6,\"front\":{\"layers\":[\(layers)]}}")) == nil)
        #expect(PreviewFile(try Self.file("{\"formatVersion\":6,\"front\":\(String(repeating: "[", count: 5000))")) == nil)
        #expect(PreviewFile(try Self.file("{\"formatVersion\":6,\"note\":\"\(String(repeating: "x", count: PreviewLimits.designSize))\"}")) == nil)
        // The largest templates are far from the limits.
        for template in BadgeTemplates.all {
            let file = try BadgeFile.write(template.design, assets: template.assets, includesPreview: false)
            #expect(PreviewFile(file)?.design(showing: [.front, .back]) != nil, "\(template.name)")
        }
    }

    /// JSON can be written with two or four bytes to a letter, and then a letter in a string can hold the byte of a quote. Counted byte by byte,
    /// everything after it would be in a string, and none of it a value.
    @Test func aDesignInOtherLettersIsNotTakenApart() throws {
        let hidden = "{\"formatVersion\":6,\"a\":\"\u{2200}\",\"front\":{\"layers\":[\(String(repeating: "0,", count: PreviewLimits.designValues * 2))0]}}"
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian, .utf16, .utf32LittleEndian, .utf32BigEndian] {
            let json = try #require(hidden.data(using: encoding))
            #expect(json.count <= PreviewLimits.designSize)
            #expect(!PreviewFile.isModest(json))
            #expect(PreviewFile(try FormatTestFile.archive([("badge.json", json)])) == nil)
        }
    }

    @Test func namesOfNothingButSlashesTakeNoTime() throws {
        let long = String(repeating: "/", count: 65_000)
        #expect(ZipReader.normalized(long + "a/b") == "a/b" && ZipReader.normalized(long).isEmpty && ZipReader.normalized("\\\\a\\b") == "a/b")
        let file = try FormatTestFile.archive([("badge.json", Data("{\"formatVersion\":6}".utf8))] + (0..<60).map { (long + "\($0)", Data()) })
        let took = WorkTimer.seconds { #expect((try? ZipReader(data: file, limits: PreviewLimits.zip))?.entries.last?.path == "59") }
        #expect(took < 0.5)
    }

    @Test func tooManyLettersFallBackToTheFilesPicture() throws {
        let long = RenderProbe.design([Layer(name: "Long", content: .text(TextContent(string: String(repeating: "word ", count: 1200))), placement: Placement(x: 5, y: 5, width: 60, height: 40))])
        #expect(try BadgePreview.icon(of: BadgePreviewTests.file(long, preview: nil), maxPixelSize: 1024) == nil)
        let soft = try #require(try BadgePreview.icon(of: BadgePreviewTests.file(long, preview: Self.green), maxPixelSize: 1024))
        #expect(soft.width == 1024)
        let sides = try #require(try BadgePreview.sides(of: BadgePreviewTests.file(long, preview: Self.green)))
        #expect(sides.width == 1600 + 128)
    }

    @Test func hugePicturesArentUnpacked() throws {
        func files(_ picture: Data) throws -> (shown: Data, own: Data) {
            var assets = AssetStore()
            let huge = assets.add(picture, fileExtension: "png")
            let design = RenderProbe.design([FormatTestFile.imageLayer("Huge", huge, x: 0, y: 0, width: 85, height: 53)])
            return (try BadgePreviewTests.file(design, assets: assets, preview: nil), try BadgePreviewTests.file(BadgePreviewTests.card(), preview: picture))
        }
        // One with more pixels than a card can use isn't tried. As the file's own picture, it's passed over and the card is drawn.
        let (shown, own) = try files(Self.blackPNG(edge: 12_000))
        #expect(shown.count < 1 << 20)
        #expect(BadgePreview.icon(of: shown, maxPixelSize: 256) == nil)
        #expect(BadgePreview.icon(of: own, maxPixelSize: 256) != nil)
        // One that only says it's huge may be no picture to macOS, and then the card has the mark for one that's missing. It's quick either way.
        for (width, height) in [(200_000, 200_000), (2_000_000_000, 2), (20_000, 20_000)] as [(UInt32, UInt32)] {
            let (shown, own) = try files(Self.png(width: width, height: height, rows: Data([0x78, 0x9C, 0x03, 0x00, 0, 0, 0, 1])))
            let took = WorkTimer.seconds {
                _ = BadgePreview.icon(of: shown, maxPixelSize: 256)
                #expect(BadgePreview.icon(of: own, maxPixelSize: 256) != nil)
            }
            #expect(took < 1)
        }
    }

    /// Some kinds are unpacked whole, and with 16 or 32 bits to a color take many times what the same picture does as a photo.
    @Test func whatAPictureTakesIsntOnlyItsPixels() throws {
        func picture(_ kind: String, bits: Int) throws -> Data {
            let isDeep = bits == 32
            let context = try #require(CGContext(data: nil, width: 60, height: 40, bitsPerComponent: bits, bytesPerRow: 0, space: RenderPaint.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                | (isDeep ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)))
            context.fill(CGRect(x: 0, y: 0, width: 30, height: 40))
            let data = NSMutableData(), destination = try #require(CGImageDestinationCreateWithData(data, kind as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            return data as Data
        }
        for (kind, bits, bytes) in [("public.jpeg", 8, 4), ("public.png", 8, 4), ("public.png", 16, 8), ("com.compuserve.gif", 8, 8), ("public.tiff", 8, 8), ("public.tiff", 16, 16), ("public.tiff", 32, 32)] {
            let read = RenderPictureSource.read(try picture(kind, bits: bits), fileExtension: "")
            #expect(PreviewFile.unpackedSize(of: read) == Double(60 * 40 * bytes), "\(kind), \(bits)")
        }
        #expect(PreviewFile.unpackedSize(of: .unreadable) == 0)
        // As large as this, a photo is tried and a PNG with 16 bits to a color isn't.
        #expect(Double(10_900 * 10_900 * 4) <= PreviewLimits.unpackedPicture && Double(10_900 * 10_900 * 8) > PreviewLimits.unpackedPicture)
    }

    /// DogTags keeps a PNG. Anything else by that name isn't its own, and macOS knows a hundred kinds that take who knows how long.
    @Test func theFilesOwnPictureIsAPNG() throws {
        let image = try #require(CGImageSourceCreateWithData(Self.green as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        for kind in ["public.tiff", "com.compuserve.gif", "public.jpeg", "public.png"] {
            let data = NSMutableData(), destination = try #require(CGImageDestinationCreateWithData(data, kind as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
            let icon = try BadgePreviewTests.icon(BadgePreviewTests.file(BadgePreviewTests.card(), preview: data as Data), 128)
            #expect(icon.pixel(100, 60).isClose(to: kind == "public.png" ? RenderPixel(0, 204, 0) : RenderPixel(0x20, 0x50, 0xC0), tolerance: 6), "\(kind)")
        }
    }

    @Test func aPictureThatExpandsTooMuchIsNotUnpacked() throws {
        let packed = Data(count: PreviewLimits.packedPicture + 1), name = String(repeating: "a", count: 64) + ".tiff"
        let design = RenderProbe.design([FormatTestFile.imageLayer("Packed", AssetID(rawValue: name), x: 0, y: 0, width: 85, height: 53)])
        let file = try FormatTestFile.archive([("badge.json", JSONEncoder().encode(design)), ("assets/\(name)", packed)], compressAll: true)
        #expect(file.count < 1 << 20)
        #expect(BadgePreview.icon(of: file, maxPixelSize: 128) == nil)
    }

    @Test func aListOfEntriesIsKeptToItsSize() throws {
        let names = (0..<200).map { "\($0)" + String(repeating: "n", count: 60_000) }
        let file = try FormatTestFile.archive([("badge.json", Data("{\"formatVersion\":6}".utf8))] + names.map { ($0, Data()) })
        #expect(throws: ZipError.tooLarge) { try ZipReader(data: file, limits: PreviewLimits.zip) }
        #expect(BadgePreview.icon(of: file, maxPixelSize: 128) == nil)
        // Without the list, reading stops looking for more.
        let cut = file.prefix(try #require(ZipTestArchive.centralDirectoryOffset(in: file)))
        let recovered = try ZipReader(data: cut, limits: PreviewLimits.zip)
        #expect(recovered.isRecovered && recovered.entries.count < 180 && recovered.contains("badge.json"))
    }

    @Test func cardsOfAnyShapeAreSafe() throws {
        for (width, height) in [("1e308", "1"), ("100000", "100000"), ("100000", "1"), ("0", "0"), ("-5", "3"), ("\"x\"", "null")] {
            let file = try Self.file("{\"formatVersion\":6,\"stock\":{\"id\":\"custom\",\"width\":\(width),\"height\":\(height),\"cornerRadius\":1e9}}")
            for picture in [BadgePreview.icon(of: file, maxPixelSize: 64), BadgePreview.sides(of: file)] {
                if let picture { #expect(picture.width >= 1 && picture.height >= 1 && max(picture.width, picture.height) <= 2402) }
            }
        }
        // A sliver has nothing to see.
        #expect(try BadgePreview.icon(of: Self.file("{\"formatVersion\":6,\"stock\":{\"id\":\"custom\",\"width\":100000,\"height\":1}}"), maxPixelSize: 512) == nil)
    }

    // MARK: Too long

    /// Once its time is up, a drawing stops between two layers, and there's no half of a card to show.
    @Test func aDrawingStopsWhenItsTimeIsUp() throws {
        let care = RenderCare(seconds: 0)
        #expect(care.isOver)
        let file = try BadgePreviewTests.file(BadgePreviewTests.card(), preview: nil)
        #expect(BadgePreview.icon(of: file, fitting: CGSize(width: 64, height: 64), care: care) == nil)
        #expect(BadgePreview.sides(of: file, pixelsPerPoint: 1, care: care) == nil)
        let own = try BadgePreviewTests.file(BadgePreviewTests.card(), preview: Self.green)
        #expect(BadgePreview.icon(of: own, fitting: CGSize(width: 1000, height: 1000), care: RenderCare(seconds: 0)) != nil)

        var options = RenderOptions.screen
        options.care = care
        let drawn = try #require(RenderProbe.render(BadgePreviewTests.card(), options: options))
        #expect(drawn.at(15, 15).isClose(to: RenderPixel(0x20, 0x50, 0xC0)))
        #expect(!RenderCare(seconds: 100).isOver)
        #expect(!RenderCare(seconds: 100, memory: .init(tidiesAt: .max, givesUpAt: .max)).isOver)
        #expect(RenderCare.memoryUsed > 1 << 20)
    }

    @Test func thousandsOfLayersEndInTime() throws {
        let layers = (0..<4000).map { index in
            var layer = RenderProbe.rectangle(.black, CGRect(x: Double(index % 40), y: Double(index % 30), width: 40, height: 20), opacity: 0.5)
            layer.shadow = Shadow(color: .black, offsetX: 5, offsetY: 5, blur: 10_000)
            return layer
        }
        let file = try BadgePreviewTests.file(RenderProbe.design(layers), preview: nil)
        let read = try #require(PreviewFile(file)?.design(showing: [.front])), care = RenderCare(seconds: 0.2)
        var options = RenderOptions.screen
        options.care = care
        // The layers after the one it's at when time is up take no time at all.
        let took = WorkTimer.seconds { _ = CardRenderer.image(of: .front, in: read.design, assets: read.assets, dpi: 300, options: options) }
        #expect(took < 2)
    }

    // MARK: Answering

    /// Waits for an answer, which comes just once.
    static func answer(from previewer: BadgePreviewer, _ make: @escaping @Sendable (RenderCare) -> CGImage?) async -> CGImage? {
        await withCheckedContinuation { answer in previewer.picture(answer: { answer.resume(returning: $0) }, make: make) }
    }

    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func raise() { lock.withLock { count += 1 } }
        var raised: Int { lock.withLock { count } }
    }

    @Test func everyFileIsAnswered() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "BadgePreviewTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = folder.appending(path: "good.dogtags"), bad = folder.appending(path: "bad.dogtags")
        try BadgeFile.write(BadgePreviewTests.card(back: CardSide()), assets: AssetStore()).write(to: good)
        try Data("no badge".utf8).write(to: bad)
        let previewer = BadgePreviewer(seconds: 60, patience: 60) { Issue.record("it's stuck") }
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask {
                    let url = [good, bad, folder.appending(path: "gone.dogtags"), folder][index % 4]
                    let picture = await withCheckedContinuation { (answer: CheckedContinuation<CGImage?, Never>) in
                        if index % 8 < 4 {
                            previewer.icon(ofFileAt: url, fitting: CGSize(width: 64, height: 64)) { answer.resume(returning: $0) }
                        } else {
                            previewer.sides(ofFileAt: url) { answer.resume(returning: $0) }
                        }
                    }
                    #expect((picture != nil) == (index % 4 == 0))
                }
            }
        }
    }

    /// One that hangs is answered without it. If it ends after all, that's that. If it doesn't, the extension is told.
    @Test func aPictureThatNeverEndsIsGivenUp() async throws {
        let stuck = Flag(), late = Flag(), end = DispatchSemaphore(value: 0)
        let previewer = BadgePreviewer(seconds: 0.05, patience: 0.3) { stuck.raise() }
        let picture = BadgePreviewTests.card()
        #expect(await Self.answer(from: previewer) { _ in end.wait(); late.raise(); return CardRenderer.thumbnail(of: .front, in: picture, assets: AssetStore(), maxPixelSize: 10) } == nil)
        #expect(late.raised == 0)
        for _ in 0..<600 where stuck.raised == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(stuck.raised == 1)
        end.signal()

        let patient = BadgePreviewer(seconds: 0.05, patience: 60) { stuck.raise() }
        #expect(await Self.answer(from: patient) { care in
            while !care.isOver { usleep(1000) }
            usleep(700_000)
            return nil
        } == nil)
        #expect(stuck.raised == 1)
        // The next one is drawn as ever.
        #expect(await Self.answer(from: BadgePreviewer(seconds: 60, patience: 60) { stuck.raise() }) { _ in
            CardRenderer.thumbnail(of: .front, in: picture, assets: AssetStore(), maxPixelSize: 10)
        } != nil)
        #expect(stuck.raised == 1)
    }

    /// One slow file beside good ones, as in any folder: they wait for it, and that isn't their own time.
    @Test func theOthersHaveTheirTimeAfterASlowOne() async throws {
        let previewer = BadgePreviewer(seconds: 0.4, patience: 60) { Issue.record("it's stuck") }, slowHasItsTurn = Flag()
        let picture = BadgePreviewTests.card()
        async let slow = Self.answer(from: previewer) { care in
            care.inTurn { () -> CGImage? in
                slowHasItsTurn.raise()
                while !care.isOver { usleep(1000) }
                return nil
            }
        }
        while slowHasItsTurn.raised == 0 { try await Task.sleep(for: .milliseconds(5)) }
        async let one = Self.answer(from: previewer) { care in care.inTurn { CardRenderer.thumbnail(of: .front, in: picture, assets: AssetStore(), maxPixelSize: 10) } }
        async let other = Self.answer(from: previewer) { care in care.inTurn { CardRenderer.thumbnail(of: .front, in: picture, assets: AssetStore(), maxPixelSize: 10) } }
        #expect(await one != nil)
        #expect(await other != nil)
        #expect(await slow == nil)
    }

    /// Before the extension ends itself, everything it was asked for has an answer, whether its turn had come or not.
    @Test func everyoneIsAnsweredBeforeTheEnd() async throws {
        let answers = Flag(), end = DispatchSemaphore(value: 0)
        let atTheEnd = await withCheckedContinuation { (ended: CheckedContinuation<Int, Never>) in
            let previewer = BadgePreviewer(seconds: 0.2, patience: 0.2) { ended.resume(returning: answers.raised) }
            previewer.picture(answer: { _ in answers.raise() }) { care in care.inTurn { end.wait(); return nil } }
            usleep(100_000)
            for _ in 0..<20 { previewer.picture(answer: { _ in answers.raise() }) { care in care.inTurn { nil } } }
        }
        end.signal()
        #expect(atTheEnd == 21)
    }

    /// Groups in groups take the stack, which the queue's own threads have little of.
    @Test func groupsAsDeepAsTheyGoAreDrawn() async throws {
        var layer = RenderProbe.rectangle(.black, CGRect(x: 5, y: 5, width: 40, height: 20))
        for _ in 0..<PreviewLimits.groupDepth { layer = RenderProbe.group([layer], opacity: 0.99) }
        let previewer = BadgePreviewer(seconds: 60, patience: 60) {}, box = CGSize(width: 64, height: 64)
        let file = try BadgePreviewTests.file(RenderProbe.design([layer]), preview: nil)
        #expect(await Self.answer(from: previewer) { BadgePreview.icon(of: file, fitting: box, care: $0) } != nil)
        let deeper = try BadgePreviewTests.file(RenderProbe.design([RenderProbe.group([layer])]), preview: nil)
        #expect(await Self.answer(from: previewer) { BadgePreview.icon(of: deeper, fitting: box, care: $0) } == nil)
    }

    // MARK: Reading

    @Test func onlyFilesAreRead() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "BadgePreviewTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "a"), empty = folder.appending(path: "b"), pipe = folder.appending(path: "c"), link = folder.appending(path: "d"), closed = folder.appending(path: "e")
        var random = ZipTestRandom(seed: 9)
        let bytes = random.bytes(3_000_000)
        try bytes.write(to: file)
        try Data().write(to: empty)
        try bytes.write(to: closed)
        #expect(mkfifo(pipe.path, 0o600) == 0 && chmod(closed.path, 0) == 0)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(BadgePreviewer.read(file) == bytes && BadgePreviewer.read(link) == bytes)
        // Opening a pipe would wait for somebody to write into it.
        for url in [empty, pipe, folder, closed, folder.appending(path: "gone")] { #expect(BadgePreviewer.read(url) == nil, "\(url.lastPathComponent)") }
        // One that's cut short after it was opened, by a download that starts over, say, is damaged and no more.
        let read = try #require(BadgePreviewer.read(file))
        #expect(truncate(file.path, 100) == 0)
        #expect(read.count == bytes.count && read.reduce(0) { $0 &+ Int($1) } >= 0)
    }

    // MARK: Memory

    /// A layer that takes ever more memory isn't waited for.
    @Test func oneThatTakesTooMuchMemoryIsGivenUp() async throws {
        let stuck = Flag(), end = DispatchSemaphore(value: 0)
        let memory = RenderCare.Memory(tidiesAt: .max, givesUpAt: .max, endsAt: RenderCare.memoryUsed + 64 << 20)
        let previewer = BadgePreviewer(seconds: 600, patience: 600, memory: memory) { stuck.raise() }
        let picture = await Self.answer(from: previewer) { _ in
            var large = [UInt8](repeating: 1, count: 256 << 20)
            large[4096] = 2
            end.wait()
            return large[4096] == 1 ? nil : CardRenderer.thumbnail(of: .front, in: BadgePreviewTests.card(), assets: AssetStore(), maxPixelSize: 10)
        }
        #expect(picture == nil)
        for _ in 0..<600 where stuck.raised == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(stuck.raised == 1)
        end.signal()
    }

    /// What's kept is everyone's who draws in the program, so only one that does nothing else lets go of it. These tests share theirs, so here
    /// it's only counted.
    @Test func onlyAProgramOfItsOwnLetsGoOfWhatsKept() {
        let turn = RenderTurn()
        func care(_ memory: RenderCare.Memory?, _ gone: Flag) -> RenderCare { RenderCare(seconds: 100, memory: memory, turn: turn) { gone.raise() } }
        let shared = Flag(), own = Flag(), tight = Flag(), full = Flag()
        #expect(care(nil, shared).inTurn { 1 } == 1)
        #expect(shared.raised == 0)
        #expect(care(.init(tidiesAt: .max, givesUpAt: .max), own).inTurn { own.raised } == 0)
        #expect(own.raised == 1)
        // Past the first limit it goes on without what was kept, and past the second it gives up.
        #expect(care(.init(tidiesAt: 0, givesUpAt: .max), tight).inTurn { tight.raised } == 1)
        #expect(care(.init(tidiesAt: 0, givesUpAt: 0), full).inTurn { 1 } == nil)
        #expect(full.raised >= 1)
        // The next one gets its turn, until there are no more.
        #expect(turn.take())
        turn.giveBack()
        #expect(turn.end() && !turn.end() && !turn.take())
        #expect(RenderCare(seconds: 100, turn: turn).inTurn { 1 } == nil)
    }

    @Test func storedPicturesAreReadWhereTheyLie() throws {
        var random = ZipTestRandom(seed: 5)
        let bytes = random.bytes(3000)
        let file = try FormatTestFile.archive([("a", bytes), ("b.json", Data(repeating: 32, count: 4000))])
        // In a slice, too, whose first byte isn't at 0.
        let shifted = (Data("junk".utf8) + file).dropFirst(4)
        for data in [file, shifted] {
            let archive = try ZipReader(data: data)
            for path in ["a", "b.json"] {
                let entry = try #require(archive.entry(path))
                #expect(try archive.readInPlace(entry) == archive.read(entry))
            }
        }
        var damaged = file
        damaged[100] ^= 1
        let broken = try ZipReader(data: damaged)
        #expect(throws: ZipError.damaged) { try broken.readInPlace(broken.entry("a")!) }
    }
}
