import ChessCore
import Foundation

/// An evaluation from White's point of view.
public enum Score: Hashable, Sendable {
    case centipawns(Int)
    /// Moves until mate: positive when White mates, negative when Black does.
    case mate(Int)
    case checkmate(winner: PieceColor)

    /// White's winning chances, 0 to 100. Uses Lichess's published curve, fitted to human games;
    /// Stockfish's own win rates assume near-perfect play and are too harsh for rating moves.
    public var whiteWinPercent: Double {
        switch self {
        case .centipawns(let cp): 50 + 50 * (2 / (1 + exp(-0.00368208 * Double(cp))) - 1)
        case .mate(let n): n > 0 ? 100 : 0
        case .checkmate(let winner): winner == .white ? 100 : 0
        }
    }
    public func winPercent(for color: PieceColor) -> Double {
        color == .white ? whiteWinPercent : 100 - whiteWinPercent
    }
    public var text: String {
        switch self {
        case .centipawns(let cp): abs(cp) < 5 ? "0.0" : String(format: "%+.1f", Double(cp) / 100)
        case .mate(let n): n > 0 ? "M\(n)" : "-M\(-n)"
        case .checkmate(let winner): winner == .white ? "1-0" : "0-1"
        }
    }
}

public struct Line: Hashable, Sendable {
    public let score: Score
    public let moves: [Move]
    public init(score: Score, moves: [Move]) { self.score = score; self.moves = moves }
}

public struct Analysis: Hashable, Sendable {
    public let depth: Int
    /// Best first.
    public let lines: [Line]
    public init(depth: Int, lines: [Line]) { self.depth = depth; self.lines = lines }
    public var score: Score { lines[0].score }
    public var best: Move? { lines[0].moves.first }
}

/// One parsed `info` line. The score is still from the mover's side, as Stockfish sends it.
struct InfoLine: Equatable {
    var depth: Int, multiPV: Int, isMate: Bool, value: Int, pv: [Move]

    init?(_ text: String) {
        let t = text.split(separator: " ")
        guard t.first == "info", !t.contains("lowerbound"), !t.contains("upperbound"),
              let pvAt = t.firstIndex(of: "pv"), let s = t.firstIndex(of: "score"), s + 2 < t.count,
              let v = Int(t[s + 2]) else { return nil }
        func number(after key: Substring) -> Int? {
            t.firstIndex(of: key).flatMap { $0 + 1 < t.count ? Int(t[$0 + 1]) : nil }
        }
        guard let depth = number(after: "depth") else { return nil }
        self.depth = depth
        multiPV = number(after: "multipv") ?? 1
        isMate = t[s + 1] == "mate"
        value = v
        pv = t[(pvAt + 1)...].compactMap { Move(uci: $0) }
        if pv.isEmpty { return nil }
    }

    func score(turn: PieceColor) -> Score {
        let v = turn == .white ? value : -value
        return isMate ? .mate(v) : .centipawns(v)
    }
}

/// chess.com-style move badges, based on how much winning chance a move gives away.
public enum MoveRating: String, CaseIterable, Sendable {
    case brilliant, great, best, excellent, good, inaccuracy, mistake, blunder, forced
    public var name: String { rawValue.capitalized }

    /// `before` is the analysis of the position the move was played in; `after` scores the result.
    public static func rate(_ move: Move, in position: Position, before: Analysis, after: Score) -> MoveRating {
        if position.legalMoves().count == 1 { return .forced }
        let mover = position.turn
        let had = before.score.winPercent(for: mover), has = after.winPercent(for: mover)
        if case .checkmate = after { return .best }
        if move == before.best {
            guard before.lines.count > 1 else { return .best }
            let alternative = before.lines[1].score.winPercent(for: mover)
            let next = position.playing(move)
            let offered = next.exchangeGain(on: move.to) - (position.capturedPiece(move)?.kind.value ?? 0)
            if offered >= 2, position[move.from]?.kind != .pawn, has >= 50, alternative < 90 { return .brilliant }
            return had - alternative >= 15 ? .great : .best
        }
        switch had - has {
        case ..<2: return .excellent
        case ..<5: return .good
        case ..<10: return .inaccuracy
        case ..<20: return .mistake
        default: return .blunder
        }
    }
}
