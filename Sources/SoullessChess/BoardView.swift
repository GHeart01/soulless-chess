import ChessCore
import EngineKit
import SwiftUI

struct BoardView: View {
    @Environment(GameModel.self) private var model
    let size: CGFloat
    private var side: CGFloat { size / 8 }

    private func center(_ s: Square) -> CGPoint {
        let x = model.flipped ? 7 - s.file : s.file, y = model.flipped ? s.rank : 7 - s.rank
        return CGPoint(x: (CGFloat(x) + 0.5) * side, y: (CGFloat(y) + 0.5) * side)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            squares
            if !model.isEditing { highlights }
            pieces
            if !model.isEditing {
                if model.showSuggestions { arrows }
                badge
            }
            if let p = model.promotion { promotionPicker(p.to) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { model.boardFrame = $0 }
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("root"))
            .onChanged { model.pointerMoved(start: $0.startLocation, now: $0.location) }
            .onEnded { model.pointerEnded(start: $0.startLocation, now: $0.location) })
    }

    private var squares: some View {
        Canvas { context, _ in
            for s in Square.all {
                let c = center(s)
                context.fill(Path(CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)),
                             with: .color(s.isLight ? Theme.lightSquare : Theme.darkSquare))
                let ink = s.isLight ? Theme.darkSquare : Theme.lightSquare
                let font = Font.system(size: side * 0.16, weight: .bold)
                if s.rank == (model.flipped ? 7 : 0) {
                    context.draw(Text(s.fileName).font(font).foregroundStyle(ink),
                                 at: CGPoint(x: c.x + side * 0.46, y: c.y + side * 0.47), anchor: .bottomTrailing)
                }
                if s.file == (model.flipped ? 7 : 0) {
                    context.draw(Text("\(s.rank + 1)").font(font).foregroundStyle(ink),
                                 at: CGPoint(x: c.x - side * 0.46, y: c.y - side * 0.47), anchor: .topLeading)
                }
            }
        }
        .frame(width: size, height: size)
    }

    private func tint(_ s: Square, _ color: Color) -> some View {
        Rectangle().fill(color).frame(width: side, height: side).position(center(s))
    }

    @ViewBuilder private var highlights: some View {
        if let move = model.game.current.move {
            tint(move.from, Theme.accent.opacity(0.42))
            tint(move.to, Theme.accent.opacity(0.55))
        }
        if model.position.isCheck, let king = model.position.kingSquare(model.position.turn) {
            RadialGradient(colors: [.red.opacity(0.9), .red.opacity(0)], center: .center, startRadius: side * 0.1, endRadius: side * 0.62)
                .frame(width: side, height: side).position(center(king))
        }
        if let s = model.selected { tint(s, Theme.accent.opacity(0.65)) }
        ForEach(Array(Set(model.targets.map(\.to))), id: \.self) { s in
            Group {
                if model.position[s] == nil {
                    Circle().fill(.black.opacity(0.24)).frame(width: side * 0.3)
                } else {
                    Circle().strokeBorder(.black.opacity(0.28), lineWidth: side * 0.08).frame(width: side * 0.96)
                }
            }
            .position(center(s))
        }
    }

    private struct Placed: Identifiable { let id: Int, piece: Piece, square: Square }

    private var pieces: some View {
        let ids = model.isEditing ? nil : model.game.current.pieceIDs
        let placed = Square.all.compactMap { s in
            model.position[s].map { Placed(id: ids?[s.index] ?? 100 + s.index, piece: $0, square: s) }
        }
        return ForEach(placed) { p in
            PieceImage(piece: p.piece)
                .frame(width: side * 0.94, height: side * 0.94)
                .opacity(model.drag?.from == p.square ? 0.25 : 1)
                .position(center(p.square))
                .transition(.opacity)
        }
        .allowsHitTesting(false)
    }

    private var arrows: some View {
        Canvas { context, _ in
            guard let lines = model.info.analysis?.lines, model.info.outcome == nil else { return }
            for (i, line) in lines.enumerated().reversed() {
                guard let move = line.moves.first else { continue }
                let a = center(move.from), b = center(move.to)
                let angle = atan2(b.y - a.y, b.x - a.x), length = hypot(b.x - a.x, b.y - a.y)
                let w = side * (i == 0 ? 0.17 : 0.1), head = w * 2.3
                var path = Path()
                path.addLines([CGPoint(x: side * 0.3, y: -w / 2), CGPoint(x: length - head, y: -w / 2),
                               CGPoint(x: length - head, y: -head * 0.58), CGPoint(x: length, y: 0),
                               CGPoint(x: length - head, y: head * 0.58), CGPoint(x: length - head, y: w / 2),
                               CGPoint(x: side * 0.3, y: w / 2)])
                path.closeSubpath()
                let color = i == 0 ? Color(hex: 0x4E9A3B) : Color(hex: 0x2F6FB5)
                context.fill(path.applying(CGAffineTransform(translationX: a.x, y: a.y).rotated(by: angle)),
                             with: .color(color.opacity(i == 0 ? 0.85 : 0.5)))
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var badge: some View {
        if model.showRatings, let rating = model.info.rating, let move = model.game.current.move {
            let c = center(move.to), d = side * 0.36
            Badge(rating: rating, size: d)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                .position(x: min(c.x + side * 0.42, size - d / 2), y: max(c.y - side * 0.42, d / 2))
                .allowsHitTesting(false)
        }
    }

    private func promotionPicker(_ to: Square) -> some View {
        let c = center(to), top = c.y < size / 2
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.35).onTapGesture { model.promotion = nil }
            VStack(spacing: 0) {
                ForEach([PieceKind.queen, .knight, .rook, .bishop], id: \.self) { kind in
                    Button { model.promote(to: kind) } label: {
                        PieceImage(piece: Piece(model.position.turn, kind)).padding(side * 0.05).frame(width: side, height: side)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Theme.lightSquare, in: RoundedRectangle(cornerRadius: 6))
            .shadow(radius: 8)
            .position(x: c.x, y: top ? side * 2 : size - side * 2)
        }
        .frame(width: size, height: size)
    }
}

struct EvalBar: View {
    @Environment(GameModel.self) private var model
    var body: some View {
        let score = model.shownScore
        let white = (score?.whiteWinPercent ?? 50) / 100
        let whiteAhead = white >= 0.5
        GeometryReader { geo in
            ZStack(alignment: model.flipped ? .top : .bottom) {
                Theme.evalBlack
                Theme.evalWhite.frame(height: geo.size.height * white)
            }
            .overlay(alignment: whiteAhead != model.flipped ? .bottom : .top) {
                Text((score?.text ?? "").replacingOccurrences(of: "+", with: "").replacingOccurrences(of: "-M", with: "M")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "-")))
                    .font(.system(size: 11, weight: .bold)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                    .foregroundStyle(whiteAhead ? Theme.evalBlack : Theme.evalWhite)
                    .padding(.vertical, 6).padding(.horizontal, 1)
            }
        }
        .animation(.easeOut(duration: 0.35), value: white)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityElement().accessibilityLabel("Evaluation \(score?.text ?? "not ready")")
        .help("Evaluation: positive is better for White")
    }
}
