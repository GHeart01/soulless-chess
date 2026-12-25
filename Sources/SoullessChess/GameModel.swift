import ChessCore
import EngineKit
import SwiftUI

@MainActor @Observable
final class GameModel {
    struct Info {
        var analysis: Analysis?
        var outcome: Game.Outcome?
        var rating: MoveRating?
        /// 0: not analysed, 1: quick look finished, 2: deep search finished.
        var stage = 0
    }
    struct Drag { var piece: Piece; var from: Square?; var location: CGPoint }
    struct Editor {
        var position: Position
        var castling: CastlingRights
        var brush: Piece?
        var error: String?
    }

    private(set) var game = Game()
    private(set) var infos = [Info()]
    var selected: Square?
    var drag: Drag?
    var boardFrame = CGRect.zero
    var promotion: (from: Square, to: Square)?
    var editor: Editor?
    var flipped = false
    var showLoad = false
    var showEngine = false

    var showSuggestions = UserDefaults.standard.object(forKey: "suggestions") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSuggestions, forKey: "suggestions") }
    }
    var showEvalBar = UserDefaults.standard.object(forKey: "evalBar") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showEvalBar, forKey: "evalBar") }
    }
    var showRatings = UserDefaults.standard.object(forKey: "ratings") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showRatings, forKey: "ratings") }
    }
    /// The side Stockfish plays, if any.
    var opponent: PieceColor? { didSet { if opponent != oldValue { if let opponent { flipped = opponent == .white }; considerReply() } } }
    var elo = UserDefaults.standard.object(forKey: "elo") as? Double ?? 1500 {
        didSet { UserDefaults.standard.set(elo, forKey: "elo") }
    }
    static let fullStrength = 3200.0
    /// Seconds for the deep search of each position, and for each of Stockfish's own moves.
    var thinkingTime = UserDefaults.standard.object(forKey: "thinkingTime") as? Int ?? 10 {
        didSet { UserDefaults.standard.set(thinkingTime, forKey: "thinkingTime") }
    }
    private(set) var isThinking = false
    /// Stockfish's chosen move, held back until the position on screen is fully analysed.
    private var reply: Move?

    private(set) var engineName = "Stockfish"
    private(set) var engineProblem: String?

    let updater: EngineUpdater
    private let analyst: UCIEngine, player: UCIEngine
    /// Changes whenever existing nodes are replaced, so results for old nodes are discarded.
    private var generation = 0
    private var running: (generation: Int, index: Int, stage: Int)?

    init() {
        let bundle = Bundle.main
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let updater = EngineUpdater(folder: support.appendingPathComponent("Soulless Chess/Engines"),
                                    builtIn: bundle.bundleURL.appendingPathComponent("Contents/Helpers/stockfish"))
        self.updater = updater
        // A newer app may ship a newer engine than one downloaded earlier.
        if let shipped = (bundle.object(forInfoDictionaryKey: "StockfishVersion") as? String).flatMap(EngineVersion.init),
           let downloaded = updater.downloadedVersion, downloaded < shipped { try? updater.useBuiltIn() }

        let threads = max(1, min(ProcessInfo.processInfo.activeProcessorCount / 2, 6))
        analyst = UCIEngine(options: ["Threads": "\(threads)", "Hash": "256"]) { ProcessTransport(executable: updater.activeEngine) }
        player = UCIEngine(options: ["Hash": "64"]) { ProcessTransport(executable: updater.activeEngine) }
        analyst.onNameChange = { [weak self] in self?.engineName = $0; self?.engineProblem = nil }
        analyst.onFailure = { [weak self] in self?.engineProblem = $0; self?.running = nil; self?.playReplyIfReady() }
        player.onFailure = { [weak self] in self?.engineProblem = $0; self?.isThinking = false }
        refresh(0)
        analyse()
    }

    // MARK: What the views show

    var position: Position { editor?.position ?? game.position }
    var info: Info { infos[game.index] }
    var isEditing: Bool { editor != nil }
    var hasCustomStart: Bool { game.nodes[0].position != .start }

    func score(at i: Int) -> Score? {
        switch infos[i].outcome {
        case .checkmate(let winner): .checkmate(winner: winner)
        case .some: .centipawns(0)
        case nil: infos[i].analysis?.score
        }
    }
    /// Falls back to the previous position while a new one is being analysed, so the bar doesn't jump.
    var shownScore: Score? { score(at: game.index) ?? (game.index > 0 ? score(at: game.index - 1) : nil) }

    var targets: [Move] {
        guard !isEditing, let from = drag?.from ?? selected else { return [] }
        return game.position.legalMoves(from: from)
    }

    var comment: (rating: MoveRating, text: String)? {
        guard showRatings, game.index > 0, let rating = info.rating, let san = game.current.san else { return nil }
        let before = game.nodes[game.index - 1].position
        var text = switch rating {
        case .brilliant: "\(san) is brilliant"
        case .great: "\(san) is a great move"
        case .best: "\(san) is best"
        case .excellent: "\(san) is excellent"
        case .good: "\(san) is good"
        case .inaccuracy: "\(san) is an inaccuracy"
        case .mistake: "\(san) is a mistake"
        case .blunder: "\(san) is a blunder"
        case .forced: "\(san) was the only move"
        }
        if [.good, .inaccuracy, .mistake, .blunder].contains(rating), let best = infos[game.index - 1].analysis?.best {
            text += ". Best was \(before.san(best))"
        }
        return (rating, text)
    }

    // MARK: Playing

    private var isOpponentsTurn: Bool { opponent == game.position.turn && game.isAtEnd && info.outcome == nil }

    func canPickUp(_ s: Square) -> Bool {
        guard let piece = position[s] else { return false }
        return isEditing || (piece.color == position.turn && !isOpponentsTurn)
    }

    /// Plays a move by squares, asking which piece to promote to when needed.
    func tryMove(from: Square, to: Square, animated: Bool) {
        let options = game.position.legalMoves(from: from).filter { $0.to == to }
        selected = nil
        guard let first = options.first else { return }
        if options.count > 1 { promotion = (from, to) } else { play(first, animated: animated) }
    }

    func promote(to kind: PieceKind) {
        guard let p = promotion else { return }
        promotion = nil
        play(Move(p.from, p.to, promotion: kind), animated: false)
    }

    func play(_ move: Move, animated: Bool = true) {
        let isReplay = !game.isAtEnd && game.nodes[game.index + 1].move == move
        var next = game
        guard next.play(move) else { return }
        change(animated: animated) {
            if !isReplay {
                if !game.isAtEnd { generation += 1 }
                infos = Array(infos.prefix(game.index + 1)) + [Info()]
            }
            game = next
            if !isReplay { refresh(game.index) }
        }
    }

    func go(to i: Int) {
        guard !isEditing, i != game.index, game.nodes.indices.contains(i) else { return }
        change(animated: true) { game.go(to: i) }
    }
    func step(_ by: Int) { go(to: game.index + by) }

    /// Back to the start of this game: the usual start, or the position that was set up or loaded.
    func reset() { load(Game(start: game.nodes[0].position)) }
    func newGame() { load(Game()) }

    func load(_ new: Game) {
        generation += 1
        change(animated: true) {
            game = new
            infos = new.nodes.map { _ in Info() }
            for i in infos.indices { refresh(i) }
        }
    }

    private func change(animated: Bool, _ body: () -> Void) {
        selected = nil; drag = nil; promotion = nil; editor = nil
        if animated { withAnimation(.easeOut(duration: 0.16), body) } else { body() }
        analyse()
        considerReply()
    }

    // MARK: Editing

    func beginEditing() {
        analyst.cancel(); running = nil
        player.cancel(); isThinking = false; reply = nil
        selected = nil; promotion = nil
        editor = Editor(position: game.position, castling: game.position.castling)
    }
    func cancelEditing() { editor = nil; analyse(); considerReply() }
    func finishEditing() {
        guard var p = editor?.position, let rights = editor?.castling else { return }
        p.castling = rights
        p.enPassant = nil
        p.halfmoveClock = 0
        p.sanitize()
        if let problem = p.problem { editor?.error = problem; return }
        load(Game(start: p))
    }
    func edit(_ body: (inout Position) -> Void) {
        guard editor != nil else { return }
        body(&editor!.position)
        editor!.error = nil
    }

    // MARK: Pointer input, shared by the board and the piece palette

    func square(at point: CGPoint) -> Square? {
        guard boardFrame.contains(point), boardFrame.width > 0 else { return nil }
        let side = boardFrame.width / 8
        let x = min(Int((point.x - boardFrame.minX) / side), 7), y = min(Int((point.y - boardFrame.minY) / side), 7)
        return flipped ? Square(file: 7 - x, rank: y) : Square(file: x, rank: 7 - y)
    }

    func pointerMoved(start: CGPoint, now: CGPoint) {
        if drag != nil { drag!.location = now; return }
        guard promotion == nil, editor?.brush == nil, let s = square(at: start),
              hypot(now.x - start.x, now.y - start.y) > 3, canPickUp(s), let piece = position[s] else { return }
        selected = isEditing ? nil : s
        drag = Drag(piece: piece, from: s, location: now)
    }

    func pointerEnded(start: CGPoint, now: CGPoint) {
        if let d = drag {
            let target = square(at: now)
            drag = nil
            if isEditing {
                edit { p in
                    if let from = d.from { p[from] = nil }
                    if let target { p[target] = d.piece }
                }
            } else if let from = d.from {
                if let target, target != from { tryMove(from: from, to: target, animated: false) }
            }
            return
        }
        if promotion != nil { promotion = nil; return }
        guard let s = square(at: now) else { return }
        if isEditing {
            if let brush = editor?.brush { edit { $0[s] = $0[s] == brush ? nil : brush } }
        } else if let from = selected, from != s, targets.contains(where: { $0.to == s }) {
            tryMove(from: from, to: s, animated: true)
        } else {
            selected = selected != s && canPickUp(s) ? s : nil
        }
    }

    // MARK: Engines

    private func refresh(_ i: Int) {
        infos[i].outcome = game.outcome(at: i)
        if game.nodes[i].position.legalMoves().isEmpty { infos[i].stage = 2 }
        rate(i)
    }

    private func rate(_ i: Int) {
        guard i > 0, infos.indices.contains(i), let move = game.nodes[i].move,
              let before = infos[i - 1].analysis, infos[i - 1].stage > 0,
              infos[i].stage > 0, let after = score(at: i) else { return }
        infos[i].rating = .rate(move, in: game.nodes[i - 1].position, before: before, after: after)
    }

    /// A quick look at the position on screen, then at any unrated moves, then a deep search of the position on screen.
    private func analyse() {
        guard !isEditing else { return }
        let here = game.index
        let next: (Int, Int)?
        if infos[here].stage < 1 { next = (here, 1) }
        else if let i = infos.indices.filter({ infos[$0].stage < 1 }).min(by: { abs($0 - here) < abs($1 - here) }) { next = (i, 1) }
        else if infos[here].stage < 2 { next = (here, 2) }
        else { next = nil }
        guard let (i, stage) = next else { analyst.cancel(); running = nil; return }
        if let r = running, r == (generation, i, stage) { return }
        running = (generation, i, stage)
        let token = generation
        analyst.search(request(i, limits: stage == 1 ? "depth 14 movetime 1500" : "depth 28 movetime \(thinkingTime * 1000)", multiPV: 3)) { [weak self] analysis in
            guard let self, self.generation == token, analysis.depth >= (self.infos[i].analysis?.depth ?? 0) else { return }
            self.infos[i].analysis = analysis
            self.rate(i); self.rate(i + 1)
        } onDone: { [weak self] _ in
            guard let self, self.generation == token else { return }
            self.running = nil
            self.infos[i].stage = max(self.infos[i].stage, stage)
            self.rate(i); self.rate(i + 1)
            self.analyse()
            self.playReplyIfReady()
        }
    }

    private func request(_ i: Int, limits: String, multiPV: Int = 1) -> UCIEngine.Request {
        .init(start: game.nodes[0].position, moves: Array(game.moves.prefix(i)),
              position: game.nodes[i].position, limits: limits, multiPV: multiPV)
    }

    private func considerReply() {
        player.cancel()
        isThinking = false
        reply = nil
        guard !isEditing, isOpponentsTurn else { return }
        isThinking = true
        let full = elo >= Self.fullStrength
        player.setOption("UCI_LimitStrength", full ? "false" : "true")
        if !full { player.setOption("UCI_Elo", "\(Int(elo))") }
        // Any change to the game cancels this search, so its answer always fits the board.
        player.search(request(game.index, limits: "depth 28 movetime \(thinkingTime * 1000)")) { [weak self] move in
            guard let self else { return }
            self.reply = move
            if move == nil { self.isThinking = false }
            self.playReplyIfReady()
        }
    }

    private func playReplyIfReady() {
        // If the analysis engine has failed, don't wait for it forever.
        guard let move = reply, info.stage >= 2 || engineProblem != nil else { return }
        reply = nil
        isThinking = false
        play(move)
    }

    /// Picks up the engine chosen in the Stockfish window.
    func restartEngines() {
        engineProblem = nil
        running = nil
        analyst.restart(); player.shutDown()
        generation += 1
        for i in infos.indices where !game.nodes[i].position.legalMoves().isEmpty { infos[i].stage = 0; infos[i].analysis = nil }
        analyse(); considerReply()
    }

    func shutDown() { analyst.shutDown(); player.shutDown() }
}
