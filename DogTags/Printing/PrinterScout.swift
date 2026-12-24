import AppKit
import ApplicationServices
import DogTagsKit
import IOKit
import IOKit.usb

/// Looks at the printers this Mac has, and the card printers plugged into it, for `PrinterRegistry` and Printer Doctor. It only
/// ever reads: nothing here prints, opens a printer, or changes a printer or its queue.
nonisolated enum PrinterScout {
    /// Something plugged into a USB port, as it introduces itself.
    struct USBDevice: Hashable, Sendable {
        var vendor: Int
        var product: Int
        var name: String
        var vendorName: String
        var serial: String?
    }

    /// The most a driver's description is read of.
    private static let largestDescription = 4 << 20

    static var host: PrinterHost {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        // This one is there only once Rosetta is installed; the parts in /usr/libexec/rosetta come with every macOS.
        let rosetta = FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
        return PrinterHost(system: [version.majorVersion, version.minorVersion], hasRosetta: rosetta)
    }

    /// Every printer with a queue, then every card printer that's plugged in without one.
    static func reports(catalog: PrinterCatalog = .standard) -> [PrinterReport] {
        let devices = usbDevices()
        var list: Unmanaged<CFArray>?
        var reports: [PrinterReport] = []
        if PMServerCreatePrinterList(nil, &list) == noErr, let printers = list?.takeRetainedValue() {
            for index in 0..<CFArrayGetCount(printers) {
                guard let pointer = CFArrayGetValueAtIndex(printers, index) else { continue }
                reports.append(report(on: OpaquePointer(pointer), devices: devices))
            }
        }
        return reports + unqueued(devices, besides: reports, catalog: catalog)
    }

    // MARK: A queue

    private static func report(on printer: PMPrinter, devices: [USBDevice]) -> PrinterReport {
        let queue = PMPrinterGetID(printer) as String? ?? "", name = PMPrinterGetName(printer) as String? ?? queue
        var uri: Unmanaged<CFURL>?
        let address = PMPrinterCopyDeviceURI(printer, &uri) == noErr ? (uri?.takeRetainedValue()).map { CFURLGetString($0) as String } : nil
        let description = description(of: printer, queue: queue)
        var model: Unmanaged<CFString>?
        PMPrinterGetMakeAndModelName(printer, &model)
        var identity = description.map { PrinterIdentity($0, address: address) } ?? PrinterIdentity(address: address)
        if identity.model?.isEmpty ?? true { identity.model = model?.takeUnretainedValue() as String? }
        var report = PrinterReport(name: name, queue: queue, address: address, identity: identity, description: description)
        report.isDefault = PMPrinterIsDefault(printer)
        readState(of: printer, into: &report)
        report.isConnected = isConnected(address, reasons: report.reasons, devices: devices)
        for path in (description?.programs.map(programPath) ?? []) + (description?.files ?? []) {
            report.access[path] = access(to: path)
            if let start = beginning(of: path) {
                let found = PrinterDiagnosis.architectures(ofProgram: start)
                if !found.isEmpty { report.architectures[path] = found }
            }
        }
        return report
    }

    /// A printer's description, read from the copy macOS keeps for its queue.
    static func description(of printer: PMPrinter, queue: String) -> PrinterDescription? {
        guard let url = descriptionURL(queue: queue), let data = contents(of: url) else {
            // Somewhere else: ask for a copy, which macOS leaves in the app's temporary folder.
            var copy: Unmanaged<CFURL>?
            guard PMPrinterCopyDescriptionURL(printer, "PMPPDDescriptionType" as CFString, &copy) == noErr, let url = copy?.takeRetainedValue() as URL? else { return nil }
            defer {
                if url.standardizedFileURL.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path) { try? FileManager.default.removeItem(at: url) }
            }
            return contents(of: url).flatMap { try? PrinterDescription(ppd: $0) }
        }
        return try? PrinterDescription(ppd: data)
    }

    /// Where macOS keeps a queue's description. A queue's name can't have a slash in it, but this one comes from outside.
    static func descriptionURL(queue: String) -> URL? {
        guard !queue.isEmpty, !queue.contains("/"), !queue.hasPrefix(".") else { return nil }
        return URL(fileURLWithPath: "/etc/cups/ppd/\(queue).ppd")
    }

    private static func contents(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: largestDescription)
    }

    private static func readState(of printer: PMPrinter, into report: inout PrinterReport) {
        var state: Unmanaged<CFDictionary>?
        guard PMPrinterCopyState(printer, &state) == noErr, let state = state?.takeRetainedValue() as? [String: Any] else { return }
        report.isPaused = state["printer-state"] as? Int == 5
        report.reasons = (state["printer-state-reasons"] as? [String] ?? []).filter { $0 != "none" }
        report.message = state["printer-state-message"] as? String ?? ""
        let names = state["marker-names"] as? [String] ?? [], levels = state["marker-levels"] as? [Int] ?? []
        report.supplies = names.enumerated().map { index, name in
            let level = levels.indices.contains(index) ? levels[index] : -1
            return .init(name: name, level: (0...100).contains(level) ? level : nil)
        }
    }

    /// Whether a printer is there. A USB one is when it's plugged in, whatever its queue last heard; for others there's only that,
    /// and nil when it says nothing.
    private static func isConnected(_ address: String?, reasons: [String], devices: [USBDevice]) -> Bool? {
        guard let address, let url = URLComponents(string: address), url.scheme == "usb" else {
            return reasons.contains { $0.hasPrefix("offline") } ? false : nil
        }
        let maker = url.host ?? "", model = String(url.path.dropFirst()), serial = url.queryItems?.first { $0.name == "serial" }?.value
        return devices.contains { device in
            if let serial, let own = device.serial { return serial == own }
            return device.name.localizedCaseInsensitiveContains(model) || "\(device.vendorName) \(device.name)".localizedCaseInsensitiveContains("\(maker) \(model)")
        }
    }

    // MARK: The driver's files

    /// Where the printing system looks for a program that's only named.
    static func programPath(_ program: String) -> String { program.hasPrefix("/") ? program : "/usr/libexec/cups/filter/\(program)" }

    /// Whether the printing system, which runs drivers as a user of its own, can open a file: everyone must be able to read it and to
    /// go through each folder on the way.
    static func access(to path: String) -> PrinterReport.Access {
        let parts = path.split(separator: "/")
        guard path.hasPrefix("/"), !parts.isEmpty, !parts.contains("..") else { return .missing }
        var folder = ""
        for part in parts.dropLast() {
            folder += "/\(part)"
            guard let mode = mode(of: folder) else { return .missing }
            if mode & S_IXOTH == 0 { return .unreadable }
        }
        guard let mode = mode(of: path) else { return .missing }
        return mode & S_IROTH == 0 ? .unreadable : .readable
    }

    private static func mode(of path: String) -> mode_t? {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_mode : nil
    }

    private static func beginning(of path: String) -> Data? {
        // The path comes from the driver, so only an ordinary file is opened. The sandbox keeps DogTags out of the folder most
        // programs are in.
        guard let mode = mode(of: path), mode & S_IFMT == S_IFREG, let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: 4096)
    }

    // MARK: USB

    static func usbDevices() -> [USBDevice] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var devices: [USBDevice] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            guard let vendor = value("idVendor") as? Int, let product = value("idProduct") as? Int else { continue }
            devices.append(USBDevice(vendor: vendor, product: product, name: value("USB Product Name") as? String ?? "",
                                     vendorName: value("USB Vendor Name") as? String ?? "", serial: value("USB Serial Number") as? String))
        }
        return devices
    }

    /// Card printers that are plugged in with nothing to print to them.
    private static func unqueued(_ devices: [USBDevice], besides reports: [PrinterReport], catalog: PrinterCatalog) -> [PrinterReport] {
        devices.compactMap { device in
            let identity = PrinterIdentity(manufacturer: device.vendorName, model: device.name, usbVendor: device.vendor)
            guard let match = catalog.match(identity), !isQueued(device, in: reports) else { return nil }
            let name = match.model.map { "\(match.maker.name) \($0.name)" } ?? (device.name.isEmpty ? match.maker.name : device.name)
            var report = PrinterReport(name: name, identity: identity)
            report.isConnected = true
            report.description = installedDescription(for: match, catalog: catalog)
            return report
        }
    }

    /// Where makers put the descriptions their drivers bring.
    static let installedDescriptions = URL(fileURLWithPath: "/Library/Printers/PPDs/Contents/Resources", isDirectory: true)

    /// The driver that's installed for a printer no queue uses yet, so nobody is sent to get it again. A Mac can have thousands of
    /// descriptions, so only files named after the maker or the model are read.
    static func installedDescription(for match: CatalogMatch, catalog: PrinterCatalog, in folder: URL = installedDescriptions) -> PrinterDescription? {
        guard let model = match.model else { return nil }
        func plain(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }
        let names = Set((match.maker.matches + [match.maker.name, model.name] + model.matches).map(plain)).filter { $0.count > 2 }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let likely = files.filter { file in names.contains { plain(file.lastPathComponent).contains($0) } }.sorted { $0.path < $1.path }
        for file in likely.prefix(200) {
            guard let description = contents(of: file).flatMap({ try? PrinterDescription(ppd: $0) }) else { continue }
            if catalog.match(PrinterIdentity(description))?.model?.id == model.id { return description }
        }
        return nil
    }

    private static func isQueued(_ device: USBDevice, in reports: [PrinterReport]) -> Bool {
        reports.contains { report in
            guard let address = report.address, address.hasPrefix("usb:") else { return false }
            if let serial = device.serial, !serial.isEmpty { return (address.removingPercentEncoding ?? address).contains(serial) }
            let name = device.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? device.name
            return !name.isEmpty && address.localizedCaseInsensitiveContains(name)
        }
    }
}
