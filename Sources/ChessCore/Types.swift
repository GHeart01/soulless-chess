public enum PieceColor: String, Hashable, Sendable, CaseIterable {
    case white = "w", black = "b"
    public var opposite: PieceColor { self == .white ? .black : .white }
    public var name: String { self == .white ? "White" : "Black" }
}

public enum PieceKind: Character, Hashable, Sendable, CaseIterable {
    case pawn = "p", knight = "n", bishop = "b", rook = "r", queen = "q", king = "k"
    public var letter: String { String(rawValue).uppercased() }
    public var value: Int {
        switch self {
        case .pawn: 1
        case .knight, .bishop: 3
        case .rook: 5
        case .queen: 9
        case .king: 100
        }
    }
}

public struct Piece: Hashable, Sendable {
    public let color: PieceColor
    public let kind: PieceKind
    public init(_ color: PieceColor, _ kind: PieceKind) { self.color = color; self.kind = kind }

    public init?(fen: Character) {
        guard let lower = fen.lowercased().first, let kind = PieceKind(rawValue: lower) else { return nil }
        self.init(fen.isUppercase ? .white : .black, kind)
    }
    public var fen: String { color == .white ? kind.letter : String(kind.rawValue) }
}

/// a1 = 0, h1 = 7, h8 = 63.
public struct Square: Hashable, Sendable {
    public let index: Int
    public init(index: Int) { self.index = index }
    public init?(file: Int, rank: Int) {
        guard (0..<8).contains(file), (0..<8).contains(rank) else { return nil }
        index = rank * 8 + file
    }
    public init?(_ name: some StringProtocol) {
        let u = Array(name.utf8)
        guard u.count == 2 else { return nil }
        self.init(file: Int(u[0]) - 97, rank: Int(u[1]) - 49)
    }
    public var file: Int { index % 8 }
    public var rank: Int { index / 8 }
    public var isLight: Bool { (file + rank) % 2 == 1 }
    public var fileName: String { String(UnicodeScalar(UInt8(97 + file))) }
    public var name: String { "\(fileName)\(rank + 1)" }
    public static let all = (0..<64).map(Square.init(index:))

    func offset(_ df: Int, _ dr: Int) -> Square? { Square(file: file + df, rank: rank + dr) }
}

public struct Move: Hashable, Sendable {
    public let from: Square
    public let to: Square
    public let promotion: PieceKind?
    public init(_ from: Square, _ to: Square, promotion: PieceKind? = nil) {
        self.from = from; self.to = to; self.promotion = promotion
    }
    public init?(uci: some StringProtocol) {
        guard uci.count == 4 || uci.count == 5,
              let from = Square(uci.prefix(2)), let to = Square(uci.dropFirst(2).prefix(2)) else { return nil }
        var promotion: PieceKind?
        if uci.count == 5 {
            guard let kind = PieceKind(rawValue: uci.last!), [.knight, .bishop, .rook, .queen].contains(kind) else { return nil }
            promotion = kind
        }
        self.init(from, to, promotion: promotion)
    }
    public var uci: String { from.name + to.name + (promotion.map { String($0.rawValue) } ?? "") }
}

public struct CastlingRights: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let whiteKing = CastlingRights(rawValue: 1)
    public static let whiteQueen = CastlingRights(rawValue: 2)
    public static let blackKing = CastlingRights(rawValue: 4)
    public static let blackQueen = CastlingRights(rawValue: 8)
    public static let all: CastlingRights = [.whiteKing, .whiteQueen, .blackKing, .blackQueen]
    static let letters: [(Character, CastlingRights)] =
        [("K", .whiteKing), ("Q", .whiteQueen), ("k", .blackKing), ("q", .blackQueen)]
}
