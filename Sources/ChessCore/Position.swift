import Foundation

public struct ChessError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Position: Hashable, Sendable {
    public var board: [Piece?]
    public var turn: PieceColor
    public var castling: CastlingRights
    public var enPassant: Square?
    public var halfmoveClock: Int
    public var fullmoveNumber: Int

    public static let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    public static let start = try! Position(fen: startFEN)

    public subscript(_ s: Square) -> Piece? {
        get { board[s.index] }
        set { board[s.index] = newValue }
    }

    // MARK: FEN

    /// Only the piece placement is required; other fields fall back to sensible values.
    public init(fen: String) throws {
        let fields = fen.split(whereSeparator: \.isWhitespace)
        guard let placement = fields.first else { throw ChessError("The position is empty.") }
        let rows = placement.split(separator: "/", omittingEmptySubsequences: false)
        guard rows.count == 8 else { throw ChessError("A FEN needs 8 ranks separated by slashes.") }
        board = Array(repeating: nil, count: 64)
        for (i, row) in rows.enumerated() {
            var file = 0
            for ch in row {
                if let skip = ch.wholeNumberValue, (1...8).contains(skip) { file += skip; continue }
                guard let piece = Piece(fen: ch), file < 8 else {
                    throw ChessError("Rank \(8 - i) of the FEN isn't valid.")
                }
                board[(7 - i) * 8 + file] = piece
                file += 1
            }
            guard file == 8 else { throw ChessError("Rank \(8 - i) of the FEN isn't 8 squares wide.") }
        }
        if fields.count > 1 {
            guard let color = PieceColor(rawValue: String(fields[1])) else {
                throw ChessError("The side to move must be “w” or “b”.")
            }
            turn = color
        } else { turn = .white }
        castling = []
        if fields.count > 2 {
            for (letter, right) in CastlingRights.letters where fields[2].contains(letter) { castling.insert(right) }
        }
        enPassant = fields.count > 3 ? Square(fields[3]) : nil
        halfmoveClock = fields.count > 4 ? min(max(Int(fields[4]) ?? 0, 0), 150) : 0
        fullmoveNumber = fields.count > 5 ? min(max(Int(fields[5]) ?? 1, 1), 5000) : 1
        sanitize()
    }

    public var fen: String { "\(positionKey) \(halfmoveClock) \(fullmoveNumber)" }

    /// The part of the FEN that decides whether two positions count as repeated.
    public var positionKey: String {
        var rows: [String] = []
        for rank in (0..<8).reversed() {
            var row = "", empty = 0
            for file in 0..<8 {
                if let p = board[rank * 8 + file] {
                    if empty > 0 { row += "\(empty)"; empty = 0 }
                    row += p.fen
                } else { empty += 1 }
            }
            if empty > 0 { row += "\(empty)" }
            rows.append(row)
        }
        let rights = String(CastlingRights.letters.filter { castling.contains($0.1) }.map(\.0))
        return "\(rows.joined(separator: "/")) \(turn.rawValue) \(rights.isEmpty ? "-" : rights) \(enPassant?.name ?? "-")"
    }

    /// Drops castling and en-passant fields that the pieces on the board don't support.
    public mutating func sanitize() {
        func has(_ index: Int, _ color: PieceColor, _ kind: PieceKind) -> Bool { board[index] == Piece(color, kind) }
        if !has(4, .white, .king) { castling.subtract([.whiteKing, .whiteQueen]) }
        if !has(60, .black, .king) { castling.subtract([.blackKing, .blackQueen]) }
        if !has(7, .white, .rook) { castling.remove(.whiteKing) }
        if !has(0, .white, .rook) { castling.remove(.whiteQueen) }
        if !has(63, .black, .rook) { castling.remove(.blackKing) }
        if !has(56, .black, .rook) { castling.remove(.blackQueen) }
        if let ep = enPassant, !enPassantIsUsable(ep) { enPassant = nil }
    }

    private func enPassantIsUsable(_ ep: Square) -> Bool {
        let up = turn == .white ? 1 : -1
        guard ep.rank == (turn == .white ? 5 : 2), self[ep] == nil,
              let origin = ep.offset(0, up), self[origin] == nil,
              let pawn = ep.offset(0, -up), self[pawn] == Piece(turn.opposite, .pawn) else { return false }
        return [-1, 1].contains { df in
            guard let from = ep.offset(df, -up), self[from] == Piece(turn, .pawn) else { return false }
            return leavesKingSafe(Move(from, ep))
        }
    }

    /// Why Stockfish can't be given this position, or nil if it can.
    public var problem: String? {
        for color in PieceColor.allCases {
            let mine = board.compactMap { $0 }.filter { $0.color == color }
            let kings = mine.filter { $0.kind == .king }.count
            if kings != 1 { return "\(color.name) needs exactly one king." }
            if mine.count > 16 { return "\(color.name) has more than 16 pieces." }
            if mine.filter({ $0.kind == .pawn }).count > 8 { return "\(color.name) has more than 8 pawns." }
        }
        if Square.all.contains(where: { ($0.rank == 0 || $0.rank == 7) && self[$0]?.kind == .pawn }) {
            return "Pawns can't stand on the first or last rank."
        }
        if isInCheck(turn.opposite) {
            return "\(turn.opposite.name) is in check, so it must be \(turn.opposite.name)’s move."
        }
        return nil
    }

    // MARK: Attacks

    static let knightSteps = [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)]
    static let straight = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    static let diagonal = [(1, 1), (1, -1), (-1, 1), (-1, -1)]

    public func kingSquare(_ color: PieceColor) -> Square? {
        board.firstIndex(of: Piece(color, .king)).map(Square.init(index:))
    }

    public func isAttacked(_ s: Square, by color: PieceColor) -> Bool {
        let back = color == .white ? -1 : 1
        for df in [-1, 1] { if let q = s.offset(df, back), self[q] == Piece(color, .pawn) { return true } }
        for (df, dr) in Self.knightSteps { if let q = s.offset(df, dr), self[q] == Piece(color, .knight) { return true } }
        for (df, dr) in Self.straight + Self.diagonal {
            if let q = s.offset(df, dr), self[q] == Piece(color, .king) { return true }
        }
        func slides(_ dirs: [(Int, Int)], _ kind: PieceKind) -> Bool {
            for (df, dr) in dirs {
                var q = s.offset(df, dr)
                while let here = q {
                    if let p = self[here] {
                        if p.color == color, p.kind == kind || p.kind == .queen { return true }
                        break
                    }
                    q = here.offset(df, dr)
                }
            }
            return false
        }
        return slides(Self.straight, .rook) || slides(Self.diagonal, .bishop)
    }

    public func isInCheck(_ color: PieceColor) -> Bool {
        kingSquare(color).map { isAttacked($0, by: color.opposite) } ?? false
    }
    public var isCheck: Bool { isInCheck(turn) }

    // MARK: Moves

    public func legalMoves() -> [Move] {
        Square.all.flatMap { legalMoves(from: $0) }
    }

    public func legalMoves(from s: Square) -> [Move] {
        pseudoMoves(from: s).filter(leavesKingSafe)
    }

    private func leavesKingSafe(_ move: Move) -> Bool {
        var next = self
        next.movePieces(move)
        return !next.isInCheck(turn)
    }

    private func pseudoMoves(from s: Square) -> [Move] {
        guard let piece = self[s], piece.color == turn else { return [] }
        var moves: [Move] = []
        func step(_ dirs: [(Int, Int)]) {
            for (df, dr) in dirs {
                if let q = s.offset(df, dr), self[q]?.color != turn { moves.append(Move(s, q)) }
            }
        }
        func slide(_ dirs: [(Int, Int)]) {
            for (df, dr) in dirs {
                var q = s.offset(df, dr)
                while let here = q {
                    if let hit = self[here] {
                        if hit.color != turn { moves.append(Move(s, here)) }
                        break
                    }
                    moves.append(Move(s, here))
                    q = here.offset(df, dr)
                }
            }
        }
        switch piece.kind {
        case .knight: step(Self.knightSteps)
        case .bishop: slide(Self.diagonal)
        case .rook: slide(Self.straight)
        case .queen: slide(Self.straight + Self.diagonal)
        case .king:
            step(Self.straight + Self.diagonal)
            moves += castlingMoves(from: s)
        case .pawn:
            let up = turn == .white ? 1 : -1
            func add(_ to: Square) {
                if to.rank == 0 || to.rank == 7 {
                    for kind in [PieceKind.queen, .rook, .bishop, .knight] { moves.append(Move(s, to, promotion: kind)) }
                } else { moves.append(Move(s, to)) }
            }
            if let one = s.offset(0, up), self[one] == nil {
                add(one)
                if s.rank == (turn == .white ? 1 : 6), let two = s.offset(0, 2 * up), self[two] == nil { add(two) }
            }
            for df in [-1, 1] {
                if let q = s.offset(df, up), self[q]?.color == turn.opposite || (q == enPassant && self[q] == nil) { add(q) }
            }
        }
        return moves
    }

    private func castlingMoves(from s: Square) -> [Move] {
        let white = turn == .white, home = white ? 4 : 60
        guard s.index == home else { return [] }
        let enemy = turn.opposite
        var moves: [Move] = []
        func clear(_ r: ClosedRange<Int>) -> Bool { r.allSatisfy { board[home + $0] == nil } }
        func safe(_ r: ClosedRange<Int>) -> Bool { r.allSatisfy { !isAttacked(Square(index: home + $0), by: enemy) } }
        if castling.contains(white ? .whiteKing : .blackKing), clear(1...2), safe(0...2) {
            moves.append(Move(s, Square(index: home + 2)))
        }
        if castling.contains(white ? .whiteQueen : .blackQueen), clear(-3 ... -1), safe(-2 ... 0) {
            moves.append(Move(s, Square(index: home - 2)))
        }
        return moves
    }

    public func isEnPassant(_ m: Move) -> Bool {
        self[m.from]?.kind == .pawn && m.from.file != m.to.file && self[m.to] == nil
    }
    public func isCastle(_ m: Move) -> Bool {
        self[m.from]?.kind == .king && abs(m.from.file - m.to.file) == 2
    }
    /// The rook's part of a castling move.
    public func castlingRookMove(_ m: Move) -> (from: Square, to: Square)? {
        guard isCastle(m) else { return nil }
        let row = m.from.rank * 8, short = m.to.file == 6
        return (Square(index: row + (short ? 7 : 0)), Square(index: row + (short ? 5 : 3)))
    }
    public func capturedPiece(_ m: Move) -> Piece? {
        isEnPassant(m) ? Piece(turn.opposite, .pawn) : self[m.to]
    }

    private mutating func movePieces(_ m: Move) {
        if isEnPassant(m) { board[m.from.rank * 8 + m.to.file] = nil }
        if let rook = castlingRookMove(m) { self[rook.to] = self[rook.from]; self[rook.from] = nil }
        let piece = self[m.from]
        self[m.to] = m.promotion.flatMap { kind in piece.map { Piece($0.color, kind) } } ?? piece
        self[m.from] = nil
    }

    /// Plays a move that is assumed to be legal.
    public func playing(_ m: Move) -> Position {
        var next = self
        let isPawn = self[m.from]?.kind == .pawn
        next.halfmoveClock = isPawn || capturedPiece(m) != nil ? 0 : halfmoveClock + 1
        next.movePieces(m)
        next.turn = turn.opposite
        if turn == .black { next.fullmoveNumber += 1 }
        next.enPassant = isPawn && abs(m.from.rank - m.to.rank) == 2
            ? Square(index: (m.from.index + m.to.index) / 2) : nil
        next.sanitize()
        return next
    }

    public var hasInsufficientMaterial: Bool {
        let rest = Square.all.filter { self[$0] != nil && self[$0]!.kind != .king }
        if rest.count <= 1 { return rest.allSatisfy { [.knight, .bishop].contains(self[$0]!.kind) } }
        return rest.allSatisfy { self[$0]!.kind == .bishop && $0.isLight == rest[0].isLight }
    }

    /// Material the side to move wins by capturing on `s`, with best play on that square.
    public func exchangeGain(on s: Square) -> Int {
        guard let target = self[s] else { return 0 }
        let captures = Square.all.filter { self[$0]?.color == turn }
            .sorted { self[$0]!.kind.value < self[$1]!.kind.value }
            .lazy.compactMap { from in self.legalMoves(from: from).first { $0.to == s } }
        guard let capture = captures.first else { return 0 }
        return max(0, target.kind.value - playing(capture).exchangeGain(on: s))
    }
}
