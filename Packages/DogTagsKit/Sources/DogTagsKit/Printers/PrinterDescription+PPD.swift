import Foundation

extension PrinterDescription {
    // PLACEHOLDER (drivers worker)
    /// Reads a PPD file (Adobe's format 4.3 with CUPS's additions). A damaged file gives what can be read of it; one that
    /// isn't a PPD throws.
    public init(ppd data: Data) throws {
        throw PrinterDescriptionError.notADescription
    }
}
