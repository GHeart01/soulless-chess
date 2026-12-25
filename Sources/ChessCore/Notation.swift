import Foundation

extension Position {
    /// Standard notation such as “Nbd7” or “exd8=Q+”.
    public func san(_ m: Move) -> String {
        guard let piece = self[m.from] else { return m.uci }
        var text: String
        if isCastle(m) {
            text = m.to.file == 6 ? "O-O" : "O-O-O"
        } else {
            let captures = capturedPiece(m) != nil
            if piece.kind == .pawn {
                text = captures ? m.from.fileName : ""
            } else {
                text = piece.kind.letter
                let rivals = Square.all.filter { $0 != m.from && self[$0] == piece }
                    .filter { legalMoves(from: $0).contains { $0.to == m.to } }
                if !rivals.isEmpty {
                    if !rivals.contains(where: { $0.file == m.from.file }) { text += m.from.fileName }
                    else if !rivals.contains(where: { $0.rank == m.from.rank }) { text += "\(m.from.rank + 1)" }
                    else { text += m.from.name }
                }
            }
            text += (captures ? "x" : "") + m.to.name
            if let kind = m.promotion { text += "=" + kind.letter }
        }
        let next = playing(m)
        if next.isCheck { text += next.legalMoves().isEmpty ? "#" : "+" }
        return text
    }

    public func move(san raw: String) -> Move? {
        var s = raw.filter { !"+#!?x=-".contains($0) }
        if s == "OO" || s == "00" || s == "OOO" || s == "000" {
            let file = s.count == 2 ? 6 : 2
            return kingSquare(turn).flatMap { legalMoves(from: $0).first { isCastle($0) && $0.to.file == file } }
        }
        var kind = PieceKind.pawn, promotion: PieceKind?
        if let c = s.first, c.isUppercase, let k = PieceKind(rawValue: Character(c.lowercased())) { kind = k; s.removeFirst() }
        if kind == .pawn, let c = s.last, c.isLetter {
            guard let k = PieceKind(rawValue: Character(c.lowercased())) else { return nil }
            promotion = k; s.removeLast()
        }
        guard s.count >= 2, let to = Square(s.suffix(2)) else { return nil }
        let hint = s.dropLast(2)
        let found = Square.all
            .filter { from in
                self[from] == Piece(turn, kind) && hint.allSatisfy { from.fileName == String($0) || "\(from.rank + 1)" == String($0) }
            }
            .flatMap { legalMoves(from: $0) }
            .filter { $0.to == to && $0.promotion == promotion }
        return found.count == 1 ? found[0] : nil
    }
}

extension Game {
    /// Reads a FEN or a PGN, whichever the text looks like.
    public init(text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ChessError("Paste a FEN or PGN first.") }
        if trimmed.split(whereSeparator: \.isWhitespace)[0].filter({ $0 == "/" }).count == 7 {
            let position = try Position(fen: trimmed)
            if let problem = position.problem { throw ChessError(problem) }
            self.init(start: position)
        } else {
            try self.init(pgn: trimmed)
        }
    }

    public init(pgn: String) throws {
        var start = Position.start
        var body = ""
        for line in pgn.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("["), l.hasSuffix("]"), !l.hasPrefix("[%") {
                if l.uppercased().hasPrefix("[FEN "), let a = l.firstIndex(of: "\""), let b = l.lastIndex(of: "\""), a < b {
                    start = try Position(fen: String(l[l.index(after: a)..<b]))
                    if let problem = start.problem { throw ChessError(problem) }
                }
            } else { body += l + "\n" }
        }
        // Drop comments and side variations, keeping the main line.
        var text = "", depth = 0, inBrace = false, inLine = false
        for ch in body {
            if inBrace { if ch == "}" { inBrace = false }; continue }
            if inLine { if ch == "\n" { inLine = false; text += " " }; continue }
            switch ch {
            case "{": inBrace = true; text += " "
            case ";": inLine = true
            case "(": depth += 1
            case ")": depth = max(0, depth - 1); text += " "
            default: if depth == 0 { text.append(ch) }
            }
        }
        self.init(start: start)
        for token in text.split(whereSeparator: \.isWhitespace) {
            if ["1-0", "0-1", "1/2-1/2", "*"].contains(token) { break }
            if token.hasPrefix("$") { continue }
            var san = token
            // “12.Nf3” and “12...Nf6”, but not castling written “0-0”.
            if let dot = token.lastIndex(of: "."), token.prefix(while: { $0 != "." }).allSatisfy(\.isNumber) {
                san = token[token.index(after: dot)...]
            }
            if san.isEmpty || san.allSatisfy({ $0.isNumber || "!?".contains($0) }) { continue }
            guard let move = position.move(san: String(san)) else {
                throw ChessError("Couldn't read the move “\(san)” after \(moves.count) half-moves.")
            }
            play(move)
        }
        guard !moves.isEmpty || start != .start else { throw ChessError("That doesn't look like a FEN or PGN.") }
    }

    public var pgn: String {
        var out = ""
        if nodes[0].position != .start {
            out = "[SetUp \"1\"]\n[FEN \"\(nodes[0].position.fen)\"]\n\n"
        }
        for (i, node) in nodes.dropFirst().enumerated() {
            let before = nodes[i].position
            if before.turn == .white { out += "\(before.fullmoveNumber). " }
            else if i == 0 { out += "\(before.fullmoveNumber)... " }
            out += node.san! + " "
        }
        return out + "*"
    }
}
