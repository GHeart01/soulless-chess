import XCTest
@testable import ChessCore

let puzzleFEN = "r1bqkb1r/pp3ppp/2p1pn2/3N4/2P2Q2/8/PPPB1PPP/R3K1NR w KQkq - 2 11"
let puzzlePGN = """
[Event "Rapid"]

1. e4 d5 2. exd5 Qxd5 3. Nc3 Qa5 4. Bc4 c6 {a comment} 5. Qf3 Nf6 6. d3 (6. Nge2 Bg4) Nbd7
7. Bd2 Ne5 8. Qf4 Nxc4 9. dxc4 e6 10. Nd5 $1 Qd8 *
"""

final class ChessCoreTests: XCTestCase {
    func perft(_ p: Position, _ depth: Int) -> Int {
        if depth == 0 { return 1 }
        let moves = p.legalMoves()
        return depth == 1 ? moves.count : moves.reduce(0) { $0 + perft(p.playing($1), depth - 1) }
    }

    /// Stockfish's own move generator is the reference, compared move by move.
    func testMoveGenerationMatchesStockfish() throws {
        let engine = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Vendor/stockfish").standardizedFileURL
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: engine.path), "run scripts/fetch-stockfish.sh")
        for (fen, depth) in [
            (Position.startFEN, 3),
            (puzzleFEN, 3),
            ("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", 3), // castling, captures
            ("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 4),                            // en-passant pins
            ("r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", 3),     // promotions, castling through check
            ("rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", 3),
            ("r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1", 3),                                 // rights lost on rook capture
        ] {
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = engine
            process.standardInput = input; process.standardOutput = output
            try process.run()
            input.fileHandleForWriting.write(Data("position fen \(fen)\ngo perft \(depth)\nquit\n".utf8))
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            var expected: [String: Int] = [:]
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: ":")
                if parts.count == 2, Move(uci: parts[0]) != nil { expected[String(parts[0])] = Int(parts[1].trimmingCharacters(in: .whitespaces)) }
            }
            XCTAssertFalse(expected.isEmpty)
            let position = try Position(fen: fen)
            let actual = Dictionary(uniqueKeysWithValues: position.legalMoves().map { ($0.uci, perft(position.playing($0), depth - 1)) })
            XCTAssertEqual(actual, expected, fen)
        }
    }

    func testPuzzleGameFromScreenshot() throws {
        let game = try Game(text: puzzlePGN)
        XCTAssertEqual(game.position.fen, puzzleFEN)
        XCTAssertEqual(game.nodes[12].san, "Nbd7")
        XCTAssertEqual(try Game(text: game.pgn).position, game.position)
    }

    func testSANRoundTrip() throws {
        for fen in [puzzleFEN, "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1",
                    "4k3/8/8/8/Q6Q/8/8/K6Q w - - 0 1", "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1"] {
            let p = try Position(fen: fen)
            for m in p.legalMoves() { XCTAssertEqual(p.move(san: p.san(m)), m, p.san(m)) }
        }
    }

    func testBranchingReplacesLaterMoves() throws {
        var game = try Game(text: "1. e4 e5 2. Nf3 Nc6")
        game.go(to: 1)
        XCTAssertTrue(game.play(Move(uci: "e7e5")!))
        XCTAssertEqual(game.nodes.count, 5, "replaying the same move keeps the line")
        game.go(to: 1)
        XCTAssertTrue(game.play(Move(uci: "c7c5")!))
        XCTAssertEqual(game.nodes.count, 3)
        XCTAssertFalse(game.play(Move(uci: "e4e6")!))
        game.go(to: -4); XCTAssertEqual(game.index, 0)
    }

    func testOutcomes() throws {
        func end(_ text: String) throws -> Game.Outcome? { let g = try Game(text: text); return g.outcome(at: g.nodes.count - 1) }
        var mate = try Game(text: "1. f3 e5 2. g4 Qh4#"); mate.go(to: 4)
        XCTAssertEqual(mate.outcome(at: 4), .checkmate(winner: .black))
        XCTAssertEqual(try end("7k/5K2/6Q1/8/8/8/8/8 b - - 0 1"), .stalemate)
        XCTAssertEqual(try end("7k/5K2/8/8/8/8/8/6N1 b - - 0 1"), .insufficientMaterial)
        XCTAssertEqual(try end("1. Nf3 Nf6 2. Ng1 Ng8 3. Nf3 Nf6 4. Ng1 Ng8"), .repetition)
        XCTAssertNil(try end("8/8/8/8/8/4k3/4p3/4K3 b - - 0 1"))
    }

    func testBadPositionsAreRefused() throws {
        for fen in ["8/8/8/8/8/8/8/K7 w - - 0 1", "k7/8/8/8/8/8/8/KR5P w - - 0 1", "k7/8/8/8/8/8/8/RK6 w - - 0 1",
                    "nonsense", "kkkkkkkkk/8/8/8/8/8/8/K7 w - - 0 1", ""] {
            XCTAssertThrowsError(try Game(text: fen), fen)
        }
        // Impossible castling and en-passant claims are dropped rather than passed on.
        XCTAssertEqual(try Position(fen: "4k3/8/8/8/8/8/8/4K3 w KQkq e6 0 1").fen, "4k3/8/8/8/8/8/8/4K3 w - - 0 1")
    }

    func testExchangeGain() throws {
        let p = try Position(fen: puzzleFEN).playing(Move(uci: "d5c7")!)
        XCTAssertEqual(p.exchangeGain(on: Square("c7")!), 0, "the queen on f4 guards c7")
    }
}
