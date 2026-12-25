import AppKit
import ChessCore
import EngineKit
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

enum Theme {
    static let background = Color(hex: 0x1C2124)
    static let panel = Color(hex: 0x262C30)
    static let raised = Color(hex: 0x343C41)
    static let text = Color(hex: 0xECEAE3)
    static let muted = Color(hex: 0xA3ACAF)
    static let accent = Color(hex: 0xE0A83C)
    static let lightSquare = Color(hex: 0xE7E2D3)
    static let darkSquare = Color(hex: 0x5E7F86)
    static let evalWhite = Color(hex: 0xF2EFE6)
    static let evalBlack = Color(hex: 0x3A4247)

    /// The pieces are vector files, drawn once at a size that stays sharp on Retina screens.
    @MainActor private static var images: [Piece: NSImage] = [:]
    @MainActor static func image(_ piece: Piece) -> NSImage {
        if let cached = images[piece] { return cached }
        let name = piece.color.rawValue + piece.kind.letter
        guard let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Pieces"),
              let vector = NSImage(contentsOf: url) else { return NSImage() }
        let size = NSSize(width: 256, height: 256)
        let image = NSImage(size: size)
        image.lockFocus()
        vector.draw(in: NSRect(origin: .zero, size: size))
        image.unlockFocus()
        images[piece] = image
        return image
    }
}

struct PieceImage: View {
    let piece: Piece
    var body: some View {
        Image(nsImage: Theme.image(piece)).resizable().interpolation(.high)
            .accessibilityLabel("\(piece.color.name) \(String(describing: piece.kind))")
    }
}

extension MoveRating {
    var color: Color {
        switch self {
        case .brilliant: Color(hex: 0x1BAAA6)
        case .great: Color(hex: 0x4F87C9)
        case .best, .excellent: Color(hex: 0x6FA043)
        case .good: Color(hex: 0x74936A)
        case .inaccuracy: Color(hex: 0xD9A520)
        case .mistake: Color(hex: 0xDB7F2E)
        case .blunder: Color(hex: 0xD0402F)
        case .forced: Color(hex: 0x7D888C)
        }
    }
}

struct Badge: View {
    let rating: MoveRating
    var size: CGFloat = 18
    var body: some View {
        ZStack {
            Circle().fill(rating.color)
            Group {
                switch rating {
                case .brilliant: Text("!!")
                case .great: Text("!")
                case .best: Image(systemName: "star.fill").font(.system(size: size * 0.52))
                case .excellent: Image(systemName: "hand.thumbsup.fill").font(.system(size: size * 0.5))
                case .good: Image(systemName: "checkmark").font(.system(size: size * 0.52, weight: .black))
                case .inaccuracy: Text("?!")
                case .mistake: Text("?")
                case .blunder: Text("??")
                case .forced: Image(systemName: "arrow.right").font(.system(size: size * 0.52, weight: .black))
                }
            }
            .font(.system(size: size * 0.62, weight: .black, design: .rounded))
            .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityElement().accessibilityLabel(rating.name)
        .help(rating.name)
    }
}
