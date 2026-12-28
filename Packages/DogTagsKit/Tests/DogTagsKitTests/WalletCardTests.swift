import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DogTagsKit

/// Passes with the person's card on them.
struct WalletCardTests {
    typealias S = WalletSamples

    private static let landscape = CGSize(width: 85.6, height: 53.98), portrait = CGSize(width: 53.98, height: 85.6)
    private static let red = RGBAColor(red: 1, green: 0, blue: 0), green = RGBAColor(red: 0, green: 1, blue: 0), blue = RGBAColor(red: 0, green: 0, blue: 1)

    private static func pass(_ change: (inout WalletPass) -> Void = { _ in }) -> WalletPass {
        var pass = S.pass
        pass.showsCard = true
        change(&pass)
        return pass
    }

    /// A red card that's green on its right half for whoever has a room.
    private static func design(_ pass: WalletPass = pass(), orientation: Orientation = .landscape, _ change: (inout BadgeDesign) -> Void = { _ in }) -> BadgeDesign {
        var design = BadgeDesign.blank(orientation: orientation)
        design.data = BadgeData(fields: S.fields)
        design.front.background = .solid(red)
        design.pass = pass
        change(&design)
        return design
    }

    private static func half(_ color: RGBAColor, channel: PrintChannel = .color) -> Layer {
        var layer = Layer(name: "Half", content: .shape(ShapeContent(kind: .rectangle, fill: .solid(color))), placement: Placement(x: landscape.width / 2, y: 0, width: landscape.width / 2, height: landscape.height))
        layer.channel = channel
        return layer
    }

    private static func open(_ design: BadgeDesign, for record: BadgeRecord = S.ana, assets: AssetStore = AssetStore()) throws -> (files: [String: Data], json: [String: Any]) {
        try S.open(try WalletPassFile.data(for: record, in: design, assets: assets, signer: PretendSigner(), date: Date(), context: S.context, keyring: SigningKeyring()))
    }

    private static func image(_ file: Data?) throws -> CGImage {
        let data = try #require(file), source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    /// The color at a place on the artwork, in its points from the top left.
    private static func color(of image: CGImage, _ x: Double, _ y: Double) throws -> [Int] {
        let scale = Double(image.width) / WalletCardLayout.artworkSize.width
        let dot = try #require(image.cropping(to: CGRect(x: Int(x * scale), y: Int(y * scale), width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: RenderPaint.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return bytes.prefix(3).map(Int.init)
    }

    // MARK: The file

    @Test func aPassWithoutTheCardIsAsItWas() throws {
        let (files, json) = try Self.open(Self.design(S.pass))
        #expect(!files.keys.contains { $0.hasPrefix("artwork") })
        #expect(json["posterGeneric"] == nil && json["footerBackgroundColor"] == nil && json["suppressHeaderDarkening"] == nil)
    }

    @Test func itHasBothKinds() throws {
        let (files, json) = try Self.open(Self.design()), without = try Self.open(Self.design(S.pass)).json
        #expect(Set(files.keys) == ["icon.png", "icon@2x.png", "icon@3x.png", "artwork@2x.png", "artwork@3x.png", "pass.json", "manifest.json", "signature"])
        // Older phones get what they got.
        for (key, value) in without {
            let now = json[key] as? NSObject, before = value as? NSObject
            #expect(now == before, "\(key)")
        }
        #expect(json["footerBackgroundColor"] as? String == "rgb(18, 58, 107)" && json["suppressHeaderDarkening"] as? Bool == true)
        let poster = try #require(json["posterGeneric"] as? [String: [[String: String]]])
        #expect(poster == [
            "primaryFields": [["key": "main1", "label": "Name", "value": "Ana Silva"], ["key": "main2", "label": "Title", "value": "Curator"]],
            "backFields": [["key": "back1", "label": "Room", "value": "Room 12"], ["key": "back2", "label": "Expires", "value": "06/2027"],
                           ["key": "back3", "label": "Found it?", "value": "Please bring it to the front desk.\nThank you."]],
        ])
    }

    @Test func cornersGoAtTheTopOrTheBack() throws {
        let pass = Self.pass { $0.entries = [WalletEntry(place: .corner, words: "{ID Number}"), WalletEntry(place: .corner, words: "B"), WalletEntry(place: .corner, words: " ")] }
        let json = try Self.open(Self.design(pass)).json, poster = try #require(json["posterGeneric"] as? [String: [[String: String]]])
        #expect(poster == ["headerFields": [["key": "corner1", "value": "000123"]], "backFields": [["key": "back1", "value": "B"]]])
    }

    @Test func theArtworkIsTheSizeAppleAsksFor() throws {
        let files = try Self.open(Self.design()).files
        for scale in 2...3 {
            let image = try Self.image(files["artwork@\(scale)x.png"])
            #expect(image.width == 358 * scale)
            #expect(image.height == 448 * scale)
            let opaque: [CGImageAlphaInfo] = [.none, .noneSkipLast, .noneSkipFirst]
            #expect(opaque.contains(image.alphaInfo))
        }
    }

    // MARK: The picture

    @Test func eachPersonGetsTheirOwnCard() throws {
        let design = Self.design {
            var half = Self.half(Self.green)
            half.rule = VisibilityRule(conditions: [RuleCondition(field: S.fields[2].id, test: .isNotEmpty)])
            $0.front.layers = [half]
        }
        let frame = Self.pass().cardLayout.frame(of: Self.landscape), y = frame.midY
        let ana = try Self.image(try Self.open(design).files["artwork@3x.png"]), bo = try Self.image(try Self.open(design, for: S.record("Bo Chen", "", "", "7", "2027-06-30")).files["artwork@3x.png"])
        let left = frame.minX + 20, right = frame.maxX - 20
        #expect(try [Self.color(of: ana, left, y), Self.color(of: ana, right, y)] == [[255, 0, 0], [0, 255, 0]])
        #expect(try [Self.color(of: bo, left, y), Self.color(of: bo, right, y)] == [[255, 0, 0], [255, 0, 0]])
        // The pass's own color is all round it, and in its rounded corners.
        for (x, y) in [(5.0, 5.0), (350, 5), (5, 440), (frame.midX, frame.maxY + 4), (frame.minX + 0.5, frame.minY + 0.5)] { #expect(try Self.color(of: ana, x, y) == [18, 58, 107], "\(x), \(y)") }
    }

    /// Its top is at the top: Core Graphics draws from the bottom up.
    @Test func itIsTheRightWayUp() throws {
        let design = Self.design { $0.front.layers = [Layer(name: "Top", content: .shape(ShapeContent(kind: .rectangle, fill: .solid(Self.blue))), placement: Placement(x: 0, y: 0, width: 85.6, height: 20))] }
        let image = try #require(WalletPassFile.artwork(of: design.merged(with: S.ana, context: S.context), assets: AssetStore(), scale: 1)), frame = Self.pass().cardLayout.frame(of: Self.landscape)
        #expect(try [Self.color(of: image, frame.midX, frame.minY + 10), Self.color(of: image, frame.midX, frame.maxY - 10)] == [[0, 0, 255], [255, 0, 0]])
    }

    /// Nobody sees UV ink in a hand, so a pass doesn't give it away.
    @Test(arguments: [PrintChannel.uv, .overlayMask, .previewOnly]) func whatIsNotSeenIsNotShown(_ channel: PrintChannel) throws {
        let design = Self.design { $0.front.layers = [Self.half(Self.green, channel: channel)] }, frame = Self.pass().cardLayout.frame(of: Self.landscape)
        #expect(try Self.color(of: try Self.image(try Self.open(design).files["artwork@2x.png"]), frame.maxX - 20, frame.midY) == [255, 0, 0])
    }

    // MARK: Where the card goes

    private static let codes: [WalletCode?] = [nil] + WalletCode.Kind.allCases.flatMap { kind in [false, true].map { WalletCode(kind: kind, words: "1", showsWords: $0) } }

    /// Every code, title and card stays clear of what Wallet draws, where the phone that leaves the least room has it.
    @Test(arguments: codes) func itKeepsClearOfTheRest(_ code: WalletCode?) {
        // Where codes begin in the artwork, at their largest, as iOS 27 drew them.
        let tops: [WalletCode.Kind: Double] = [.qr: 204.9, .aztec: 188.8, .pdf417: 273.4, .code128: 278.8]
        for title in ["", "Harbor"] {
            let layout = WalletPass(title: title, code: code).cardLayout
            for size in [Self.landscape, Self.portrait, CGSize(width: 300, height: 10), CGSize(width: 10, height: 300), CGSize(width: 74, height: 105)] {
                let frame = layout.frame(of: size)
                #expect(frame.minX >= 28 - 0.001 && frame.maxX <= 330.001 && frame.minY >= (title.isEmpty ? 12 : 48) - 0.001)
                #expect(frame.maxY <= (code.map { (tops[$0.kind] ?? 0) - ($0.showsWords ? 14 : 0) } ?? 336) - 4)
                #expect(abs(frame.width / frame.height - size.width / size.height) < 0.001 * size.width / size.height)
                #expect(abs(frame.midX - 179) < 0.001)
            }
        }
    }

    /// An ordinary card is all but as wide as there's room for, with a QR code under it.
    @Test func aCardIsLargeWithNothingOverIt() {
        let large = WalletPass(code: WalletCode(words: "1")).cardLayout.frame(of: Self.landscape), small = WalletPass(title: "Harbor", code: WalletCode(words: "1")).cardLayout.frame(of: Self.landscape)
        #expect(large.width > 290 && small.width < 245)
    }

    @Test(arguments: [CGSize.zero, CGSize(width: -1, height: 5), CGSize(width: Double.nan, height: 5), CGSize(width: Double.infinity, height: 5)]) func aCardOfNoSizeIsNowhere(_ size: CGSize) {
        #expect(WalletPass().cardLayout.frame(of: size) == .zero)
    }

    // MARK: Keeping it, and what's wrong

    @Test func theBadgeRemembersIt() throws {
        let pass = Self.pass()
        #expect(try JSONDecoder().decode(WalletPass.self, from: JSONEncoder().encode(pass)) == pass)
        // One from before there was a choice has no card on it.
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.pass()))
        var old = try #require(written as? [String: Any])
        old["showsCard"] = nil
        #expect(try JSONDecoder().decode(WalletPass.self, from: JSONSerialization.data(withJSONObject: old)).showsCard == false)
    }

    @Test func whatIsWrongOnTheCardIsSaidAndKeepsNoPassBack() {
        let layers = [Layer(name: "Photo", content: .placeholder(PlaceholderContent(kind: .photo, field: S.photo)), placement: Placement(x: 0, y: 0, width: 20, height: 25))]
        let with = Self.design { $0.front.layers = layers }.passProblems(for: S.ana, context: S.context)
        let without = Self.design(S.pass) { $0.front.layers = layers }.passProblems(for: S.ana, context: S.context)
        #expect(without.isEmpty && with.map(\.kind) == [.missingPicture] && !with.contains(where: \.keepsPassFromBeingMade))
    }
}
