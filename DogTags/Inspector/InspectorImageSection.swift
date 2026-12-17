import AppKit
import DogTagsKit
import SwiftUI

/// Pictures: how they fill their frame, a mask, the crop, replacing the picture, and whether it has the pixels to
/// print sharply at its size.
struct InspectorImageSection: View {
    let target: InspectorTarget
    let images: [ImageContent]
    let units: LengthUnit

    var body: some View {
        let target = target
        Section("Image") {
            InspectorPopUp(title: "Scaling", value: target.shared { $0.image?.scaling }, choices: ImageScaling.allCases,
                           label: \.title) { scaling in
                target.edit("Change Scaling") { $0.image?.scaling = scaling }
            }
            InspectorPopUp(title: "Mask", value: target.shared { $0.image?.mask }, choices: MaskShape.allCases,
                           label: \.title) { mask in
                target.edit("Change Mask") { $0.image?.mask = mask }
            }
            if images.contains(where: { $0.mask == .roundedRectangle }) {
                LengthField(title: "Corner radius", commonMillimeters: maskCornerRadius, unit: units, range: 0...500)
            }
            HStack {
                if images.contains(where: { $0.crop != .unit }) {
                    Button("Reset Crop") {
                        target.edit("Reset Crop") { $0.image?.crop = .unit }
                    }
                    .help("Show all of the picture again")
                }
                Spacer()
                Button(target.isSingle ? "Replace Image…" : "Replace Images…") {
                    InspectorImageReplacement.choose(for: target)
                }
                .help("Put another picture in this frame")
            }
            if target.isSingle, let image = images.first, let layer = target.layers.first {
                details(image, frame: layer.placement.frame.size)
            }
        }
    }

    private var maskCornerRadius: Binding<Double?> {
        target.number("Change Corner Radius", key: "maskCornerRadius",
                      read: { layer in layer.image.flatMap { $0.mask == .roundedRectangle ? $0.maskCornerRadius : nil } },
                      write: { layer, radius in
                          guard var image = layer.image, image.mask == .roundedRectangle else { return }
                          image.maskCornerRadius = radius
                          layer.image = image
                      })
    }

    /// The picture's own size, and the resolution it prints at.
    @ViewBuilder private func details(_ image: ImageContent, frame: CGSize) -> some View {
        let isVector = image.asset.fileExtension == "pdf"
        LabeledContent("Picture",
                       value: "\(InspectorNumbers.whole(image.pixelWidth)) × \(InspectorNumbers.whole(image.pixelHeight)) \(isVector ? "pt" : "px")")
        if let dpi = InspectorImageInfo.resolution(of: image, in: frame) {
            LabeledContent("Resolution") {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(InspectorNumbers.whole(dpi)) dpi")
                        .monospacedDigit()
                    if dpi < InspectorImageInfo.softResolution {
                        Label("May print soft", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .help("Pictures look their best printed at 300 dpi. Use a larger picture, or make this one smaller.")
                    }
                }
            }
        } else if isVector {
            LabeledContent("Resolution", value: "Sharp at any size")
        }
    }
}

/// How sharply a picture prints.
enum InspectorImageInfo {
    /// Below this many dots per inch a picture may print soft.
    static let softResolution = 200.0

    /// The pixels per inch of the cropped picture where it's printed, in a frame measured in millimeters, at its
    /// scaling. Nil for a PDF, which prints sharp at any size.
    static func resolution(of image: ImageContent, in frame: CGSize) -> Double? {
        guard image.asset.fileExtension != "pdf" else { return nil }
        let pixelsAcross = image.pixelWidth * image.crop.width, pixelsDown = image.pixelHeight * image.crop.height
        guard pixelsAcross > 0, pixelsDown > 0, frame.width > 0, frame.height > 0 else { return nil }
        // The resolution across and down if that side of the picture spanned the frame exactly.
        let across = pixelsAcross / (frame.width / Units.millimetersPerInch)
        let down = pixelsDown / (frame.height / Units.millimetersPerInch)
        switch image.scaling {
        // Filling the frame, the picture grows until both sides cover it, so the side with fewer pixels to spare
        // spans it exactly. Stretched, the softer side is what shows.
        case .fill, .stretch: return min(across, down)
        // Fitting inside the frame, it grows only until one side spans it: the side with more pixels to spare.
        case .fit: return max(across, down)
        }
    }
}

/// Replace Image…: another picture in the same frames.
enum InspectorImageReplacement {
    /// Asks for a picture and puts it in place of the target's pictures.
    static func choose(for target: InspectorTarget) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImageImport.readableTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Replace"
        panel.message = target.isSingle ? "Choose a picture to put in this one’s place."
            : "Choose a picture to put in place of the selected ones."
        let window = target.controller.document?.windowForSheet
        let finish: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            if !replace(target, with: url) {
                // After the open panel's sheet has gone.
                DispatchQueue.main.async { cantUse(url, in: window) }
            }
        }
        if let window {
            panel.beginSheetModal(for: window) { finish($0) }
        } else {
            finish(panel.runModal())
        }
    }

    /// Puts the picture at `url` in place of the target's pictures, keeping their frames. Their crops are reset (the
    /// old one doesn't fit a new picture), and a layer named after its old file takes the new file's name. False if
    /// the file isn't a picture DogTags can place.
    @discardableResult
    static func replace(_ target: InspectorTarget, with url: URL) -> Bool {
        guard let file = ImageImport.read(url),
              let size = ImageImport.pixelSize(of: file.data, fileExtension: file.fileExtension) else { return false }
        let asset = target.controller.addAsset(file.data, fileExtension: file.fileExtension)
        let fileName = url.lastPathComponent
        target.edit(target.isSingle ? "Replace Image" : "Replace Images") { layer in
            guard var image = layer.image else { return }
            if let old = image.originalName {
                if layer.name == old {
                    layer.name = fileName
                } else if layer.name == (old as NSString).deletingPathExtension {
                    layer.name = (fileName as NSString).deletingPathExtension
                }
            }
            image.asset = asset
            image.pixelWidth = size.width
            image.pixelHeight = size.height
            image.crop = .unit
            image.originalName = fileName
            layer.image = image
        }
        return true
    }

    private static func cantUse(_ url: URL, in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = "“\(url.lastPathComponent)” can’t be used as a picture."
        alert.informativeText = "DogTags can place PNG, JPEG, HEIC, TIFF, GIF, BMP, WebP and PDF files."
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
}
