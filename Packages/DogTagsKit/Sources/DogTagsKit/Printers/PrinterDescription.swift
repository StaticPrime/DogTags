import CoreGraphics
import Foundation

/// What a printer's driver says about it: its options, its papers and the files it's made of, read from the PPD file macOS
/// keeps for each printer (see `init(ppd:)`).
public struct PrinterDescription: Hashable, Sendable {
    /// One choice of an option, or one paper.
    public struct Choice: Hashable, Identifiable, Sendable {
        /// The driver's word for it, which a print is sent with: "YMCKO".
        public var id: String
        /// What the driver calls it on screen: "YMCKO Color Ribbon".
        public var title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    /// Something that can be chosen for a print.
    public struct Option: Hashable, Identifiable, Sendable {
        public enum Kind: Sendable { case pickOne, pickMany, boolean }

        /// The driver's word for it, without its star: "SmartRibbon".
        public var keyword: String
        public var title: String
        /// The group it's listed in; nil for none.
        public var group: String?
        public var kind: Kind
        public var defaultChoice: String?
        public var choices: [Choice]

        public var id: String { keyword }

        public init(keyword: String, title: String, group: String? = nil, kind: Kind = .pickOne, defaultChoice: String? = nil, choices: [Choice]) {
            self.keyword = keyword
            self.title = title
            self.group = group
            self.kind = kind
            self.defaultChoice = defaultChoice
            self.choices = choices
        }

        public func offers(_ choice: String) -> Bool { choices.contains { $0.id == choice } }
    }

    public struct Paper: Hashable, Identifiable, Sendable {
        public var id: String
        public var title: String
        /// In points, as the paper is fed.
        public var size: CGSize
        /// The part that can be printed on, in points from the bottom-left corner; the whole paper when the driver doesn't say.
        public var printable: CGRect

        public init(id: String, title: String, size: CGSize, printable: CGRect? = nil) {
            self.id = id
            self.title = title
            self.size = size
            self.printable = printable ?? CGRect(origin: .zero, size: size)
        }
    }

    /// Choices that can't be made together.
    public struct Conflict: Hashable, Sendable {
        /// The driver's word for each option and its choice; a nil choice means any but "None", "False" or "Off".
        public var choices: [Part]

        public struct Part: Hashable, Sendable {
            public var keyword: String
            public var choice: String?

            public init(keyword: String, choice: String?) {
                self.keyword = keyword
                self.choice = choice
            }
        }

        public init(_ choices: [Part]) { self.choices = choices }
    }

    public var manufacturer = ""
    public var modelName = ""
    /// The name with the driver's own words in it: "EPSON XP-4200 Series-AirPrint".
    public var nickName = ""
    /// The driver's version, as it writes it: "1.25.353".
    public var version = ""
    /// The printer's IEEE 1284 id, by key: ["MFG": "IDP", "MDL": "SMART-21 Printer"].
    public var deviceID: [String: String] = [:]
    /// macOS's own driverless printing.
    public var isAirPrint = false
    /// A queue macOS makes for a scanner, which can't print.
    public var isScannerOnly = false
    public var isColor = true
    public var defaultResolution: String?
    public var options: [Option] = []
    public var papers: [Paper] = []
    public var defaultPaper: String?
    public var conflicts: [Conflict] = []
    /// The programs that turn a page into the printer's language: a name ("rastertosmart51", in CUPS's own folder) or a full path.
    public var programs: [String] = []
    /// Other files the driver uses, as full paths: color profiles, print dialog panels.
    public var files: [String] = []

    public init() {}

    public func option(_ keyword: String) -> Option? { options.first { $0.keyword == keyword } }

    /// The conflicts among `chosen` (option keyword to choice), with the driver's defaults for the rest.
    public func conflicts(in chosen: [String: String]) -> [Conflict] {
        func value(_ keyword: String) -> String? { chosen[keyword] ?? option(keyword)?.defaultChoice }
        return conflicts.filter { conflict in
            !conflict.choices.isEmpty && conflict.choices.allSatisfy { part in
                guard let value = value(part.keyword) else { return false }
                return part.choice.map { $0 == value } ?? !["None", "False", "Off"].contains(value)
            }
        }
    }
}

/// Why a printer's description can't be read.
public enum PrinterDescriptionError: Error, Hashable, Sendable {
    case notADescription
    case tooLarge
}
