import AppKit
import ApplicationServices
import DogTagsKit

/// The printers DogTags knows something of: card printers, and inkjets with a tray for cards.
enum CardPrinters {
    struct Printer: Equatable {
        let queue: String
        let profile: PrinterProfile
    }

    #if DEBUG
    /// Checks put printers of their own in place of the one a print is set to: nil for one DogTags doesn't know.
    static var standIn: ((NSPrintInfo) -> Printer?)?
    #endif

    /// The printer a print is set to, if it's one of them.
    static func printer(for info: NSPrintInfo) -> Printer? {
        #if DEBUG
        if let standIn { return standIn(info) }
        #endif
        guard let queue = PrinterFacts.id(of: info), let profile = PrinterRegistry.shared.profile(for: info), isKnown(profile) else { return nil }
        return Printer(queue: queue, profile: profile)
    }

    static func isKnown(_ profile: PrinterProfile) -> Bool { profile.match?.model != nil || profile.settings.contains { $0.role.isTrack } }

    /// Whether this Mac has any. One that hasn't is given the print panel macOS makes, with nothing about card printers in it.
    static var isAnyHere: Bool {
        #if DEBUG
        if let standIn { return standIn(NSPrintInfo.shared) != nil }
        #endif
        return PrinterFacts.names.contains { printer(named: $0) != nil }
    }

    static func printer(named name: String) -> Printer? { NSPrinter(name: name) == nil ? nil : printer(for: PrinterFacts.info(forPrinter: name)) }

    /// Whether a printer prints on cards and nothing else.
    static func isCardPrinter(named name: String) -> Bool { printer(named: name)?.profile.isCardPrinter ?? false }
}

/// A print's settings as its driver reads them, by the driver's words.
enum DriverOptions {
    /// Print settings write a dot in a name as an underscore, which only macOS's own names have.
    static func read(_ info: NSPrintInfo) -> [String: String] {
        var options: [String: String] = [:]
        for case let (keyword as String, value as String) in info.printSettings { options[keyword] = value }
        return options
    }

    /// Changes what's different, and leaves the rest alone.
    static func write(_ options: [String: String], over old: [String: String], in info: NSPrintInfo) {
        for keyword in old.keys where options[keyword] == nil { info.printSettings.removeObject(forKey: keyword) }
        for (keyword, value) in options where old[keyword] != value { info.printSettings[keyword] = value }
    }

    /// Where a print's settings keep what DogTags put among them, so a preset that has the options has this too.
    private static let sentKey = "com_pugglesoft_DogTags_DriverOptions"

    /// Changes the options DogTags has set to `wanted`, taking out what isn't needed any longer.
    static func change(_ info: NSPrintInfo, to wanted: [String: String]) {
        change(info) { $0.change(&$1, to: wanted) }
        agreeOnSides(wanted, in: info)
    }

    /// Takes out the options DogTags has set, when another printer is picked.
    static func takeOut(of info: NSPrintInfo) { change(info) { $0.takeOut(of: &$1) } }

    private static func change(_ info: NSPrintInfo, by change: (inout SentOptions, inout [String: String]) -> Void) {
        let old = read(info)
        var options = old, sent = self.sent(in: info)
        change(&sent, &options)
        write(options, over: old, in: info)
        let kept = sent.list
        if kept.isEmpty { info.printSettings.removeObject(forKey: sentKey) } else { info.printSettings[sentKey] = kept }
    }

    static func sent(in info: NSPrintInfo) -> SentOptions { SentOptions(list: info.printSettings[sentKey]) }

    /// Leaves the options as they are and forgets that DogTags set them, for a print that's on its way: drivers needn't see it.
    static func forgetSent(in info: NSPrintInfo) { info.printSettings.removeObject(forKey: sentKey) }

    /// macOS has a setting of its own for two-sided printing, which the panel can show. Once someone has changed it, it's kept the
    /// same as the driver's, so the job isn't sent with both.
    private static func agreeOnSides(_ wanted: [String: String], in info: NSPrintInfo) {
        guard let duplex = wanted["Duplex"], info.printSettings["com_apple_print_PrintSettings_PMDuplexing"] != nil else { return }
        let mode = duplex == "None" ? kPMDuplexNone : duplex == "DuplexTumble" ? kPMDuplexTumble : kPMDuplexNoTumble
        PMSetDuplex(OpaquePointer(info.pmPrintSettings()), PMDuplexMode(mode))
    }
}
