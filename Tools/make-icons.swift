#!/usr/bin/env swift
// Renders the DogTags app icon at every size macOS needs.
// Usage: swift Tools/make-icons.swift DogTags/Resources/Assets.xcassets/AppIcon.appiconset
import AppKit

let outputFolder = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// The size being drawn, as a fraction of the 1024-point design: shadows are measured in pixels, so they shrink with it.
var shadowScale: CGFloat = 1

func shadow(_ hex: UInt32, _ alpha: CGFloat, blur: CGFloat, y: CGFloat) -> NSShadow {
    let shadow = NSShadow()
    shadow.shadowColor = color(hex, alpha)
    shadow.shadowBlurRadius = blur * shadowScale
    shadow.shadowOffset = NSSize(width: 0, height: y * shadowScale)
    return shadow
}

/// The light blue body's gradient (top, bottom), its base fill and the shade its shadows take.
let body = (top: UInt32(0xE8F0FF), bottom: UInt32(0xA6C3F7), base: UInt32(0xC6D9FB), shade: UInt32(0x0A2A6B))
/// The badge's own blue, the logo's: the lanyard, the header and the photo.
let blue: UInt32 = 0x0A5ADF

/// Draws the icon in a 1024x1024 design space with a top-left origin.
func drawIcon() {
    // Body: a light blue rounded square on the macOS icon grid (824pt body, 100pt margin).
    let bodyRect = NSRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    shadow(body.shade, 0.30, blur: 22, y: -10).set()
    color(body.base).setFill()
    bodyPath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(body.top), ending: color(body.bottom))!.draw(in: bodyPath, angle: 90)

    // The lanyard: two straps coming down from the top edge in a V, joined by a metal crimp, and a clip hanging from it.
    let middle: CGFloat = 560
    NSGraphicsContext.saveGraphicsState()
    bodyPath.addClip()
    for (top, bottom) in [(NSPoint(x: 414, y: 40), NSPoint(x: middle - 6, y: 276)),
                          (NSPoint(x: 706, y: 40), NSPoint(x: middle + 6, y: 276))] {
        let strap = NSBezierPath()
        strap.move(to: top)
        strap.line(to: bottom)
        strap.lineWidth = 56
        color(blue).setStroke()
        strap.stroke()
        // A lighter stripe down the middle of each strap.
        strap.lineWidth = 14
        color(0x4D8BF0).setStroke()
        strap.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()

    let metal = NSGradient(colors: [color(0xF7F9FA), color(0xC9D3D8), color(0xA9B6BD)], atLocations: [0, 0.55, 1],
                           colorSpace: .sRGB)!
    // The clip's tongue, which goes down through the badge's slot.
    let tongue = NSBezierPath(roundedRect: NSRect(x: middle - 24, y: 270, width: 48, height: 104), xRadius: 12, yRadius: 12)
    NSGraphicsContext.saveGraphicsState()
    shadow(body.shade, 0.25, blur: 8, y: -3).set()
    color(0xB7C3C9).setFill()
    tongue.fill()
    NSGraphicsContext.restoreGraphicsState()
    metal.draw(in: tongue, angle: 0)
    // The crimp that holds the straps.
    let crimp = NSBezierPath(roundedRect: NSRect(x: middle - 40, y: 236, width: 80, height: 60), xRadius: 16, yRadius: 16)
    NSGraphicsContext.saveGraphicsState()
    shadow(body.shade, 0.30, blur: 10, y: -4).set()
    color(0xB7C3C9).setFill()
    crimp.fill()
    NSGraphicsContext.restoreGraphicsState()
    metal.draw(in: crimp, angle: 0)

    // The white badge, a portrait card with rounded corners, a little right of the middle to leave room for the paw.
    let card = NSRect(x: 380, y: 330, width: 360, height: 540)
    let cardPath = NSBezierPath(roundedRect: card, xRadius: 34, yRadius: 34)
    NSGraphicsContext.saveGraphicsState()
    shadow(body.shade, 0.28, blur: 20, y: -10).set()
    NSColor.white.setFill()
    cardPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Its header, in the badge's blue, with the slot punch the clip goes through.
    NSGraphicsContext.saveGraphicsState()
    cardPath.addClip()
    color(blue).setFill()
    NSRect(x: card.minX, y: card.minY, width: card.width, height: 104).fill()
    NSGraphicsContext.restoreGraphicsState()
    let slot = NSBezierPath(roundedRect: NSRect(x: middle - 42, y: card.minY + 24, width: 84, height: 24), xRadius: 12, yRadius: 12)
    color(0x063C9C).setFill()
    slot.fill()
    // The tongue shows in front of the slot down to its middle, as if it went through.
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1024, height: card.minY + 36)).addClip()
    metal.draw(in: tongue, angle: 0)
    NSGraphicsContext.restoreGraphicsState()

    // The photo: a head and shoulders in a rounded frame.
    let photo = NSRect(x: middle - 84, y: card.minY + 136, width: 168, height: 168)
    let photoPath = NSBezierPath(roundedRect: photo, xRadius: 24, yRadius: 24)
    color(0xDCE8FE).setFill()
    photoPath.fill()
    NSGraphicsContext.saveGraphicsState()
    photoPath.addClip()
    color(blue).setFill()
    NSBezierPath(ovalIn: NSRect(x: middle - 38, y: photo.minY + 30, width: 76, height: 76)).fill()
    NSBezierPath(ovalIn: NSRect(x: middle - 70, y: photo.minY + 116, width: 140, height: 120)).fill()
    NSGraphicsContext.restoreGraphicsState()

    // The name and a line under it.
    color(0x0B1F45).setFill()
    NSBezierPath(roundedRect: NSRect(x: middle - 112, y: photo.maxY + 34, width: 224, height: 30), xRadius: 15, yRadius: 15).fill()
    color(0xA8C4F6).setFill()
    NSBezierPath(roundedRect: NSRect(x: middle - 76, y: photo.maxY + 84, width: 152, height: 22), xRadius: 11, yRadius: 11).fill()
    NSBezierPath(roundedRect: NSRect(x: middle - 52, y: photo.maxY + 124, width: 104, height: 22), xRadius: 11, yRadius: 11).fill()

    // Paw print badge on the left, overlapping the badge's lower-left corner, as on every PuggleSoft icon.
    let center = NSPoint(x: 330, y: 716)
    let pads: [NSRect] = [
        NSRect(x: center.x - 92, y: center.y - 30, width: 184, height: 150),
        NSRect(x: center.x - 152, y: center.y - 112, width: 70, height: 88),
        NSRect(x: center.x - 82, y: center.y - 168, width: 72, height: 92),
        NSRect(x: center.x + 10, y: center.y - 168, width: 72, height: 92),
        NSRect(x: center.x + 82, y: center.y - 112, width: 70, height: 88),
    ]
    NSGraphicsContext.saveGraphicsState()
    shadow(0x7C2D12, 0.25, blur: 12, y: -6).set()
    NSColor.white.setFill()
    for pad in pads { NSBezierPath(ovalIn: pad.insetBy(dx: -18, dy: -18)).fill() }
    NSGraphicsContext.restoreGraphicsState()
    color(0xFFB020).setFill()
    for pad in pads { NSBezierPath(ovalIn: pad).fill() }
}

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    shadowScale = CGFloat(size) / 1024
    let transform = NSAffineTransform()
    transform.translateX(by: 0, yBy: CGFloat(size))
    transform.scaleX(by: CGFloat(size) / 1024, yBy: -CGFloat(size) / 1024)
    transform.concat()
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try! FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
let sizes: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
var images: [[String: String]] = []
for (points, scale) in sizes {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try! render(size: points * scale).write(to: outputFolder.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! json.write(to: outputFolder.appendingPathComponent("Contents.json"))
print("Wrote \(sizes.count) icons to \(outputFolder.path)")
