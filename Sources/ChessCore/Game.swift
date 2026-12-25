/// A line of play that can be stepped through. Playing a new move part-way replaces what followed.
public struct Game: Sendable {
    public struct Node: Sendable {
        public let position: Position
        public let move: Move?
        public let san: String?
        /// A stable number for the piece on each square, so the board can animate pieces between nodes.
        public let pieceIDs: [Int?]
    }

    public enum Outcome: Hashable, Sendable {
        case checkmate(winner: PieceColor), stalemate, insufficientMaterial, fiftyMoves, repetition
        public var text: String {
            switch self {
            case .checkmate(let winner): "Checkmate. \(winner.name) wins"
            case .stalemate: "Draw by stalemate"
            case .insufficientMaterial: "Draw: not enough pieces to checkmate"
            case .fiftyMoves: "Draw by the 50-move rule"
            case .repetition: "Draw by repetition"
            }
        }
    }

    public private(set) var nodes: [Node]
    public private(set) var index = 0

    public init(start: Position = .start) {
        nodes = [Node(position: start, move: nil, san: nil,
                      pieceIDs: start.board.enumerated().map { $1 == nil ? nil : $0 })]
    }

    public var current: Node { nodes[index] }
    public var position: Position { current.position }
    public var moves: [Move] { nodes.compactMap(\.move) }
    public var isAtEnd: Bool { index == nodes.count - 1 }

    public mutating func go(to i: Int) { index = min(max(i, 0), nodes.count - 1) }

    @discardableResult
    public mutating func play(_ move: Move) -> Bool {
        let before = current
        guard before.position.legalMoves(from: move.from).contains(move) else { return false }
        // Replaying the move that is already next just steps forward.
        if !isAtEnd, nodes[index + 1].move == move { index += 1; return true }
        var ids = before.pieceIDs
        if before.position.isEnPassant(move) { ids[move.from.rank * 8 + move.to.file] = nil }
        if let rook = before.position.castlingRookMove(move) {
            ids[rook.to.index] = ids[rook.from.index]; ids[rook.from.index] = nil
        }
        ids[move.to.index] = ids[move.from.index]; ids[move.from.index] = nil
        nodes.removeSubrange((index + 1)...)
        nodes.append(Node(position: before.position.playing(move), move: move,
                          san: before.position.san(move), pieceIDs: ids))
        index += 1
        return true
    }

    public func outcome(at i: Int) -> Outcome? {
        let p = nodes[i].position
        if p.legalMoves().isEmpty { return p.isCheck ? .checkmate(winner: p.turn.opposite) : .stalemate }
        if p.hasInsufficientMaterial { return .insufficientMaterial }
        if p.halfmoveClock >= 100 { return .fiftyMoves }
        let key = p.positionKey
        if nodes[...i].filter({ $0.position.positionKey == key }).count >= 3 { return .repetition }
        return nil
    }
}
