import DogTagsKit
import Foundation
import IOKit
import IOKit.usb
import IOKit.usb.IOUSBLib

/// A real printer's pipes, through IOKit's USB library.
///
/// It's the older of macOS's two ways, on purpose: the sandbox lets an app with the USB entitlement open devices through this one
/// (`IOUSBInterfaceUserClientV3`), and has no rule for what the IOUSBHost framework opens.
///
/// Everything here but `interface(of:)` and `holder(of:)`, which read macOS's list of devices, needs a printer to try. It's kept to single
/// calls: whatever can be decided without one is decided in `USBWire`, `USBTrouble` and `USBPrinterSetting`.
nonisolated final class IOKitPipes: USBPipes, @unchecked Sendable {
    private typealias Interface = UnsafeMutablePointer<UnsafeMutablePointer<IOUSBInterfaceInterface500>?>

    private let interface: Interface
    private let device: UInt64
    private let out: UInt8, back: UInt8?
    private let number: UInt8

    var hasWayBack: Bool { back != nil }

    // MARK: The library

    private static func id(_ text: String) -> CFUUID { CFUUIDCreateFromString(nil, text as CFString) }
    // The library's header has these as macros, which Swift doesn't see.
    static let interfaceClientID = "2D9786C6-9EF3-11D4-AD51-000A27052861"
    private static let plugInID = "C244E858-109C-11D4-91D4-0050E4C6426F", interfaceID = "6C0D38C3-B093-4EA7-809B-09FB5DDDAC16"

    // MARK: macOS's list of devices

    /// The device with this place in the list, to be released by whoever asked; 0 when it's gone.
    private static func service(_ device: UInt64) -> io_service_t {
        guard let matching = IORegistryEntryIDMatching(device) else { return 0 }
        return IOServiceGetMatchingService(kIOMainPortDefault, matching)
    }

    static func isPluggedIn(_ device: UInt64) -> Bool {
        let service = service(device)
        guard service != 0 else { return false }
        IOObjectRelease(service)
        return true
    }

    /// The part of a device that prints, to be released by whoever asked; 0 when it has none. This only reads the list. `kind` is the
    /// number USB has for what a part does, 7 for printing; nil takes any.
    static func interface(of device: UInt64, kind: Int? = 7) -> io_service_t {
        let service = service(device)
        guard service != 0 else { return 0 }
        defer { IOObjectRelease(service) }
        var found: io_service_t = 0
        eachPart(of: service) { part, own in
            guard found == 0, kind == nil || own == kind, IOObjectRetain(part) == KERN_SUCCESS else { return }
            found = part
        }
        return found
    }

    /// Goes through a device's parts and what each does, which macOS has written in its list.
    static func eachPart(of device: io_service_t, _ body: (_ part: io_service_t, _ kind: Int) -> Void) {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(device, kIOServicePlane, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let part = IOIteratorNext(iterator), part != 0 {
            defer { IOObjectRelease(part) }
            guard IOObjectConformsTo(part, "IOUSBHostInterface") != 0, let kind = IORegistryEntryCreateCFProperty(part, "bInterfaceClass" as CFString, nil, 0)?.takeRetainedValue() as? Int else { continue }
            body(part, kind)
        }
    }

    /// The program that has an interface open, as far as the list says.
    static func holder(of interface: io_service_t) -> String? {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(interface, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let child = IOIteratorNext(iterator), child != 0 {
            defer { IOObjectRelease(child) }
            if let holder = USBTrouble.holder(from: IORegistryEntryCreateCFProperty(child, "IOUserClientCreator" as CFString, nil, 0)?.takeRetainedValue() as? String) { return holder }
        }
        return nil
    }

    // MARK: Opening

    /// Takes a printer over. It's nobody else's until `close`.
    init(device: UInt64, name: String) throws {
        // Whatever goes wrong with a device in a check goes wrong with the owner's.
        guard DeviceAccess.isAllowed else { throw DeviceAccess.refusal }
        let service = Self.interface(of: device)
        guard service != 0 else {
            throw Self.isPluggedIn(device) ? DirectError.notReached("\(name) is plugged in, but doesn’t say it’s a printer. Turn it off and on again, then try once more.") : USBTrouble.unplugged(name)
        }
        defer { IOObjectRelease(service) }

        var plugIn: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?, score: Int32 = 0
        let made = IOCreatePlugInInterfaceForService(service, Self.id(Self.interfaceClientID), Self.id(Self.plugInID), &plugIn, &score)
        guard made == kIOReturnSuccess, let plugIn, let calls = plugIn.pointee?.pointee else { throw USBTrouble.opening(made, name: name, holder: Self.holder(of: service)) }
        var found: Interface?
        _ = withUnsafeMutablePointer(to: &found) { pointer in
            pointer.withMemoryRebound(to: LPVOID?.self, capacity: 1) { calls.QueryInterface(plugIn, CFUUIDGetUUIDBytes(Self.id(Self.interfaceID)), $0) }
        }
        _ = calls.Release(plugIn)
        guard let interface = found, let usb = interface.pointee?.pointee else { throw USBTrouble.opening(kIOReturnUnsupported, name: name) }

        let opened = usb.USBInterfaceOpen(interface)
        guard opened == kIOReturnSuccess else {
            _ = usb.Release(interface)
            throw USBTrouble.opening(opened, name: name, isPluggedIn: Self.isPluggedIn(device), holder: Self.holder(of: service))
        }
        do {
            let pipes = try Self.pipes(of: interface, name: name)
            (out, back, number) = pipes
        } catch {
            _ = usb.USBInterfaceClose(interface)
            _ = usb.Release(interface)
            throw error
        }
        self.interface = interface
        self.device = device
    }

    /// Sets the printer to the way of working that answers, if it has one, and finds the two pipes.
    private static func pipes(of interface: Interface, name: String) throws -> (out: UInt8, back: UInt8?, number: UInt8) {
        guard let usb = interface.pointee?.pointee else { throw USBTrouble.opening(kIOReturnNoDevice, name: name) }
        var settings: [USBPrinterSetting] = [], last: UnsafeMutablePointer<IOUSBDescriptorHeader>?
        let any = UInt16(kIOUSBFindInterfaceDontCare)
        for _ in 0..<32 {
            var request = IOUSBFindInterfaceRequest(bInterfaceClass: any, bInterfaceSubClass: any, bInterfaceProtocol: any, bAlternateSetting: any)
            guard let next = usb.FindNextAltInterface(interface, last, &request) else { break }
            next.withMemoryRebound(to: IOUSBInterfaceDescriptor.self, capacity: 1) {
                settings.append(USBPrinterSetting(number: $0.pointee.bAlternateSetting, kind: $0.pointee.bInterfaceClass, way: $0.pointee.bInterfaceProtocol))
            }
            last = next
        }
        guard let setting = USBPrinterSetting.best(of: settings) else {
            throw DirectError.notReached("\(name) doesn’t take prints over USB in a way DogTags knows.")
        }
        var current: UInt8 = 0
        if usb.GetAlternateSetting(interface, &current) != kIOReturnSuccess || current != setting.number {
            let changed = usb.SetAlternateInterface(interface, setting.number)
            guard changed == kIOReturnSuccess else { throw USBTrouble.opening(changed, name: name) }
        }
        var count: UInt8 = 0, number: UInt8 = 0
        guard usb.GetNumEndpoints(interface, &count) == kIOReturnSuccess, usb.GetInterfaceNumber(interface, &number) == kIOReturnSuccess else {
            throw USBTrouble.opening(kIOReturnError, name: name)
        }
        var out: UInt8?, back: UInt8?
        for pipe in 1...max(count, 1) {
            var direction: UInt8 = 0, endpoint: UInt8 = 0, kind: UInt8 = 0, size: UInt16 = 0, interval: UInt8 = 0
            guard usb.GetPipeProperties(interface, pipe, &direction, &endpoint, &kind, &size, &interval) == kIOReturnSuccess, Int(kind) == kUSBBulk else { continue }
            if Int(direction) == kUSBOut { out = out ?? pipe } else if Int(direction) == kUSBIn { back = back ?? pipe }
        }
        guard let out else { throw DirectError.notReached("\(name) doesn’t take prints over USB in a way DogTags knows.") }
        return (out, setting.way == 2 ? back : nil, number)
    }

    // MARK: Using

    private var usb: IOUSBInterfaceInterface500? { interface.pointee?.pointee }

    func write(_ bytes: UnsafeRawBufferPointer) -> IOReturn {
        guard let usb, let start = bytes.baseAddress else { return kIOReturnNoDevice }
        return usb.WritePipe(interface, out, UnsafeMutableRawPointer(mutating: start), UInt32(bytes.count))
    }

    func read(into buffer: UnsafeMutableRawBufferPointer) -> (result: IOReturn, count: Int) {
        guard let usb, let back else { return (kIOReturnNoDevice, 0) }
        var count = UInt32(buffer.count)
        let result = usb.ReadPipe(interface, back, buffer.baseAddress, &count)
        return (result, min(Int(count), buffer.count))
    }

    func clear(_ pipe: USBPipe) -> IOReturn {
        guard let usb, let number = pipe == .out ? out : back else { return kIOReturnNoDevice }
        return usb.ClearPipeStallBothEnds(interface, number)
    }

    func abort() {
        guard let usb else { return }
        _ = usb.AbortPipe(interface, out)
        if let back { _ = usb.AbortPipe(interface, back) }
    }

    func isAnswering() -> Bool {
        guard let usb else { return false }
        var state: UInt8 = 0
        // Every USB printer has this question: it asks for one byte, and changes nothing.
        let result = withUnsafeMutablePointer(to: &state) { state in
            var request = IOUSBDevRequestTO(bmRequestType: 0xA1, bRequest: 1, wValue: 0, wIndex: UInt16(number), wLength: 1, pData: state, wLenDone: 0, noDataTimeout: 2000, completionTimeout: 4000)
            return usb.ControlRequestTO(interface, 0, &request)
        }
        // One that won't tell has still answered.
        return result == kIOReturnSuccess || result == USBTrouble.stopped
    }

    func isPluggedIn() -> Bool { Self.isPluggedIn(device) }

    func close() {
        guard let usb else { return }
        _ = usb.USBInterfaceClose(interface)
        _ = usb.Release(interface)
    }
}

/// Whether anything real may be opened: never in a launch with a `-DT…` flag, which is there to check or picture DogTags. Such a launch
/// has only what it's given, and this Mac's own ports.
nonisolated enum DeviceAccess {
    static var isAllowed: Bool { !KeyStores.isDebugLaunch }
    static let refusal = DirectError.notReached("DogTags doesn’t use real printers while it’s being checked.")
}
