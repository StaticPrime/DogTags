import Foundation
import Testing
@testable import DogTagsKit

/// What shows on a pass, and what there's no room for.
struct WalletLayoutTests {
    private func pass(_ counts: [WalletEntry.Place: Int], code: WalletCode.Kind?) -> WalletPass {
        // The places are mixed, as they can be in the list.
        let most = counts.values.max() ?? 0
        let entries = (0..<most).flatMap { number in
            WalletEntry.Place.allCases.filter { number < counts[$0] ?? 0 }.map { WalletEntry(place: $0, label: "\($0.rawValue) \(number + 1)", words: "x") }
        }
        return WalletPass(entries: entries, code: code.map { WalletCode(kind: $0, words: "1") })
    }

    private func labels(_ entries: [WalletEntry]) -> [String] { entries.map(\.label) }

    @Test func eachPlaceHasItsMost() {
        let layout = pass([.corner: 5, .main: 2, .below: 6, .bottom: 5, .back: 30], code: .pdf417).layout
        #expect(WalletEntry.Place.allCases.map { layout[$0].count } == [3, 1, 4, 4, 30])
        #expect(labels(layout.left) == ["main 2", "corner 4", "corner 5", "below 5", "bottom 5", "below 6"])
        #expect(WalletEntry.Place.allCases.map(WalletLayout.most) == [3, 1, 4, 4, nil])
    }

    /// A square code leaves room for four in the two lower places together, and what's below comes first.
    @Test(arguments: [WalletCode.Kind.qr, .aztec]) func aSquareCodeTakesRoom(_ kind: WalletCode.Kind) {
        let layout = pass([.below: 3, .bottom: 3], code: kind).layout
        #expect(labels(layout[.below]) == ["below 1", "below 2", "below 3"] && labels(layout[.bottom]) == ["bottom 1"])
        #expect(labels(layout.left) == ["bottom 2", "bottom 3"])
        #expect(pass([.below: 6, .bottom: 1], code: kind).layout[.bottom].isEmpty)
        #expect(pass([.below: 2, .bottom: 2], code: kind).layout.left.isEmpty)
    }

    @Test(arguments: [WalletCode.Kind.pdf417, .code128, nil]) func aStripOrNoCodeDoesNot(_ kind: WalletCode.Kind?) {
        let layout = pass([.below: 4, .bottom: 4], code: kind).layout
        #expect(layout.left.isEmpty && layout[.bottom].count == 4)
    }

    @Test func emptyEntriesMakeRoomForTheNext() {
        var pass = pass([.main: 2], code: nil)
        #expect(labels(pass.layout.left) == ["main 2"])
        pass.entries[0].words = " \n"
        #expect(labels(pass.layout[.main]) == ["main 2"] && pass.layout.left.isEmpty)
    }
}
