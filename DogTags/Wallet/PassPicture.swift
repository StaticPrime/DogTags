import DogTagsKit
import SwiftUI

/// A picture of a pass, front or back, laid out as Apple Wallet lays out a pass of its plainest kind. It's a likeness: a phone chooses its own letters
/// and sizes. What's too long for its place gets smaller, and then cut, as it does there.
struct PassPicture: View {
    let face: PassFace
    let logo: CGImage?
    let photo: CGImage?
    /// What fills the front of one with the card on it, once it's drawn.
    var artwork: CGImage?
    var side = PassSide.front

    /// A phone's own measurements, which everything's drawn in before it's made to fit.
    static let size = CGSize(width: 320, height: 440)

    var body: some View {
        Group {
            switch side {
            case .back: back
            case .front: if let card = face.card { poster(card) } else { front }
            case .older: front
            }
        }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.15)) }
    }

    // MARK: The front

    private var front: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                if let logo {
                    Image(decorative: logo, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .frame(maxWidth: WalletLayout.logoSize.width, maxHeight: WalletLayout.logoSize.height, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !face.title.isEmpty { Text(face.title).font(.system(size: 17, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7) }
                Spacer(minLength: 0)
                ForEach(face.lines[.corner] ?? []) { line($0, size: 17, alignment: .trailing) }
            }
            .frame(height: WalletLayout.logoSize.height)
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) { ForEach(face.lines[.main] ?? []) { line($0, size: 28) } }
                Spacer(minLength: 0)
                if let photo {
                    Image(decorative: photo, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                        .frame(width: photoSize(photo).width, height: photoSize(photo).height)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
            .frame(height: 96, alignment: .top)
            .padding(.top, 8)
            row(.below).padding(.top, 6)
            row(.bottom).padding(.top, 8)
            Spacer(minLength: 0)
            if let code = face.code { PassCodePicture(code: code, symbol: face.symbol).frame(maxWidth: .infinity) }
        }
        .foregroundStyle(face.ink.swiftUIColor)
        .padding(EdgeInsets(top: 8, leading: 14, bottom: 14, trailing: 14))
        .frame(width: Self.size.width, height: Self.size.height)
        .background(face.background.swiftUIColor)
    }

    // MARK: The front with the card on it

    /// Where Wallet begins the band along the bottom, and how far the code hangs over its edge, in the picture's own measurements.
    private static let band = 330.0, overhang = 10.0

    private func poster(_ card: PassFace.Card) -> some View {
        ZStack(alignment: .top) {
            face.background.swiftUIColor
            if let artwork {
                // It's as tall as the pass, and what's too wide is cut off at both sides.
                Image(decorative: artwork, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill).frame(width: Self.size.width, height: Self.size.height)
            }
            HStack(alignment: .center, spacing: 8) {
                if !face.title.isEmpty { Text(face.title).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(face.labelInk.swiftUIColor).lineLimit(1).frame(maxWidth: 109, alignment: .leading) }
                Spacer(minLength: 0)
                if let corner = card.corner {
                    VStack(alignment: .trailing, spacing: 0) {
                        if !corner.label.isEmpty { Text(corner.label.localizedUppercase).font(.system(size: 13, weight: .bold)).foregroundStyle(face.labelInk.swiftUIColor) }
                        Text(corner.words).font(.system(size: 13, design: .monospaced))
                    }
                    .lineLimit(1)
                }
            }
            .frame(height: 44)
            .padding(.horizontal, 12)
            HStack(alignment: .top, spacing: 10) {
                ForEach(card.lines) { one in
                    let isLast = one.id == card.lines.last?.id && card.lines.count > 1
                    bandLine(one, alignment: isLast ? .trailing : .leading).frame(maxWidth: .infinity, alignment: isLast ? .trailing : .leading)
                }
            }
            .padding(EdgeInsets(top: Self.band + 30, leading: 12, bottom: 0, trailing: 12))
            if let code = face.code {
                PassCodePicture(code: code, symbol: face.symbol).scaleEffect(0.9, anchor: .bottom).frame(height: Self.band + Self.overhang, alignment: .bottom)
            }
        }
        .foregroundStyle(face.ink.swiftUIColor)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(face.background.swiftUIColor)
    }

    /// In the letters Wallet has there, which are all as wide as each other.
    private func bandLine(_ line: PassFace.Line, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            if !line.label.isEmpty { Text(line.label).font(.system(size: 11, design: .monospaced)).foregroundStyle(face.labelInk.swiftUIColor) }
            Text(line.words).font(.system(size: 14.5, design: .monospaced)).minimumScaleFactor(0.5)
        }
        .lineLimit(1)
    }

    /// As large as Wallet has room for, and never long and thin.
    private func photoSize(_ photo: CGImage) -> CGSize {
        let most = WalletLayout.photoSize, shapes = WalletLayout.photoAspects
        let shape = min(max(Double(photo.width) / Double(max(photo.height, 1)), shapes.lowerBound), shapes.upperBound)
        return shape > most.width / most.height ? CGSize(width: most.width, height: most.width / shape) : CGSize(width: most.height * shape, height: most.height)
    }

    /// Lines beside one another, each with its share of the width.
    @ViewBuilder private func row(_ place: WalletEntry.Place) -> some View {
        let lines = face.lines[place] ?? []
        if !lines.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                ForEach(lines) { one in line(one, size: 17).frame(maxWidth: one.id == lines.last?.id && lines.count > 1 ? nil : .infinity, alignment: .leading) }
            }
        }
    }

    private func line(_ line: PassFace.Line, size: CGFloat, alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(line.label.isEmpty ? " " : line.label).textCase(.uppercase).font(.system(size: 11, weight: .semibold)).foregroundStyle(face.labelInk.swiftUIColor)
            Text(line.words).font(.system(size: size, weight: size > 20 ? .light : .regular)).minimumScaleFactor(0.6)
        }
        .lineLimit(1)
    }

    // MARK: The back

    private var back: some View {
        let lines = face.card?.back ?? face.lines[.back] ?? []
        return VStack(alignment: .leading, spacing: 0) {
            Text(face.organization.isBlank ? "Pass Details" : face.organization).font(.system(size: 17, weight: .semibold)).lineLimit(1).frame(maxWidth: .infinity).padding(.bottom, 12)
            if lines.isEmpty {
                Text("Nothing on the back").font(.system(size: 15)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            if !line.label.isBlank { Text(line.label).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1) }
                            Text(line.words).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 8)
                        if line.id != lines.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        // What there's no room for here is a scroll away on the phone.
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(.quaternary)
        .background(.background)
    }
}

/// The code on its white panel.
private struct PassCodePicture: View {
    let code: WalletCode
    let symbol: BarcodeSymbol?

    var body: some View {
        VStack(spacing: 4) {
            if let symbol {
                Canvas { context, size in
                    // Whole dots, so there are no seams between the squares.
                    let width = size.width / Double(max(symbol.columns, 1)), height = size.height / Double(max(symbol.rows, 1))
                    var path = Path()
                    for row in 0..<symbol.rows {
                        for column in 0..<symbol.columns where symbol[column, row] {
                            path.addRect(CGRect(x: Double(column) * width, y: Double(row) * height, width: width, height: height))
                        }
                    }
                    context.fill(path, with: .color(.black), style: FillStyle(antialiased: false))
                }
                .frame(width: code.kind.isSquare ? 126 : 250, height: code.kind.isSquare ? 126 : 56)
            } else {
                Image(systemName: "questionmark").font(.system(size: 34)).foregroundStyle(.gray)
                    .frame(width: code.kind.isSquare ? 126 : 250, height: code.kind.isSquare ? 126 : 56)
            }
            if code.showsWords, !code.words.isBlank {
                Text(PassFace.oneLine(code.words)).font(.system(size: 12)).foregroundStyle(.black).lineLimit(1).truncationMode(.middle).frame(maxWidth: code.kind.isSquare ? 200 : 250)
            }
        }
        .padding(10)
        .background(.white, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// The picture as large as there's room for.
struct FittedPassPicture: View {
    let picture: PassPicture

    var body: some View {
        GeometryReader { room in
            let scale = max(min(room.size.width / PassPicture.size.width, room.size.height / PassPicture.size.height), 0.1)
            picture
                .scaleEffect(scale)
                .frame(width: room.size.width, height: room.size.height)
        }
    }
}
