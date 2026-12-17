import CoreText
import Foundation

/// Everything in the package that makes Core Text ask the system's font service for fonts: making a font the process
/// hasn't used yet, and laying out text, which finds fonts for characters a font lacks.
///
/// The service has been seen to stop answering a process for good when that process has many requests waiting at once
/// while another process also asks for fonts (two test runs side by side, or tests beside the app). So requests go
/// through here one thread at a time, each face is asked for once and made in other sizes from the font already found,
/// and fonts that aren't installed are never asked for by name: Core Text then looks for downloadable fonts, which can
/// block for a long time.
final class FontRequests: @unchecked Sendable {
    static let shared = FontRequests()

    /// Recursive, so work done under it (laying out text) can make the fonts it needs.
    private let lock = NSRecursiveLock()
    private var faces: [Face: CTFont] = [:]
    /// Far more faces than real badges use; damaged files can name any number.
    private let faceLimit = 512

    /// A face as a design names it: its PostScript name, and its family for when that name isn't installed.
    private struct Face: Hashable {
        var name: String
        var family: String
    }

    /// What badges fall back to when neither a face nor its family is installed.
    static let fallbackFamily = "Helvetica Neue"

    /// Runs `body`, which may make Core Text ask for fonts, while no other thread does through here.
    func one<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    /// The installed fonts' PostScript names, read once. Only ever touched under the lock, so the lock is always taken
    /// before the list is first read, never while it is.
    private static let installedPostScriptNames: Set<String> = {
        Set(CTFontManagerCopyAvailablePostScriptNames() as? [String] ?? [])
    }()

    /// The installed font families by their lowercased names, read once, under the lock like the names above.
    private static let installedFamilies: [String: String] = {
        let names = CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []
        return Dictionary(names.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
    }()

    /// `family` as installed, whatever its case; nil when it isn't installed.
    static func installedFamily(_ family: String) -> String? {
        shared.one { installedFamilies[family.lowercased()] }
    }

    /// The font `spec` names, at `size` points: its face by PostScript name; failing that, its family; failing that,
    /// Helvetica Neue. A stand-in family keeps the weight and slant the missing face's name suggests.
    func font(_ spec: FontSpec, size: Double) -> CTFont {
        one {
            let key = Face(name: spec.name, family: spec.family)
            let face: CTFont
            if let known = faces[key] {
                face = known
            } else {
                if faces.count >= faceLimit { faces.removeAll() }
                face = Self.face(key)
                faces[key] = face
            }
            let points = size.isFinite && size > 0 ? size : FontSpec.default.size
            return CTFontCreateCopyWithAttributes(face, CGFloat(points), nil, nil)
        }
    }

    private static func face(_ key: Face) -> CTFont {
        if installedPostScriptNames.contains(key.name) {
            return CTFontCreateWithName(key.name as CFString, 12, nil)
        }
        let traits = traits(suggestedBy: key.name)
        let family = installedFamilies[key.family.lowercased()] ?? fallbackFamily
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute as String: family] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        guard !traits.isEmpty else { return font }
        return CTFontCreateCopyWithSymbolicTraits(font, 12, nil, traits, traits) ?? font
    }

    /// Bold and italic, as a PostScript name like "Montserrat-BoldItalic" says.
    private static func traits(suggestedBy name: String) -> CTFontSymbolicTraits {
        let style = name.split(separator: "-").dropFirst().joined().lowercased()
        var traits: CTFontSymbolicTraits = []
        if ["bold", "black", "heavy", "semibold", "demi"].contains(where: style.contains) { traits.insert(.traitBold) }
        if style.contains("italic") || style.contains("oblique") { traits.insert(.traitItalic) }
        return traits
    }
}
