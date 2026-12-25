import ChessCore
import Foundation

/// How text reaches an engine. The Mac app runs a separate program; an iPhone app would
/// implement this over a compiled-in Stockfish.
public protocol EngineTransport: AnyObject {
    /// Both callbacks arrive on the main queue.
    var onLine: ((String) -> Void)? { get set }
    var onExit: (() -> Void)? { get set }
    func start() throws
    func send(_ line: String)
    func stop()
}

/// Talks UCI to one engine. Runs one search at a time: a new request stops the current search
/// and waits for it to finish, so late output is never mistaken for the new position's.
@MainActor
public final class UCIEngine {
    public struct Request {
        public var start: Position, moves: [Move], position: Position
        public var limits: String, multiPV: Int
        /// `start` and `moves` lead to `position`; the engine needs the history to see repetitions.
        public init(start: Position, moves: [Move], position: Position, limits: String, multiPV: Int = 1) {
            self.start = start; self.moves = moves; self.position = position
            self.limits = limits; self.multiPV = multiPV
        }
    }
    private struct Job {
        let request: Request, onUpdate: (Analysis) -> Void, onDone: (Move?) -> Void
    }
    private enum State { case off, starting, idle, searching, stopping }

    public private(set) var name: String?
    public var onNameChange: ((String) -> Void)?
    public var onFailure: ((String) -> Void)?

    private let makeTransport: () -> EngineTransport
    private var transport: EngineTransport?
    private var state = State.off
    private var running: Job?, pending: Job?
    private var partial: [Int: InfoLine] = [:]
    private var options: [String: String]
    private var sentOptions: [String: String] = [:]
    private var crashes = 0

    public init(options: [String: String] = [:], transport: @escaping () -> EngineTransport) {
        self.options = options
        makeTransport = transport
    }

    public func start() {
        guard state == .off else { return }
        let t = makeTransport()
        transport = t
        sentOptions = [:]
        state = .starting
        t.onLine = { [weak self, weak t] line in
            MainActor.assumeIsolated { if let self, self.transport === t { self.receive(line) } }
        }
        t.onExit = { [weak self, weak t] in
            MainActor.assumeIsolated { if let self, self.transport === t { self.exited() } }
        }
        do { try t.start(); t.send("uci") } catch {
            transport = nil; state = .off
            onFailure?("Stockfish couldn't start: \(error.localizedDescription)")
        }
    }

    public func shutDown() {
        let t = transport
        transport = nil; state = .off; running = nil; pending = nil
        t?.stop()
    }

    /// Restarts with whatever program the transport now points to.
    public func restart() { shutDown(); crashes = 0; start() }

    /// Takes effect from the next search.
    public func setOption(_ key: String, _ value: String) { options[key] = value }

    /// The position must be valid and have at least one legal move.
    public func search(_ request: Request, onUpdate: @escaping (Analysis) -> Void = { _ in },
                       onDone: @escaping (Move?) -> Void) {
        pending = Job(request: request, onUpdate: onUpdate, onDone: onDone)
        switch state {
        case .idle: beginPending()
        case .searching: state = .stopping; transport?.send("stop")
        case .off: start()
        case .starting, .stopping: break
        }
    }

    /// Abandons the current and any waiting search without calling back.
    public func cancel() {
        pending = nil
        if state == .searching { state = .stopping; transport?.send("stop") }
    }

    private func beginPending() {
        state = .idle
        guard let job = pending else { return }
        pending = nil
        running = job
        partial = [:]
        var wanted = options
        wanted["MultiPV"] = "\(job.request.multiPV)"
        for (key, value) in wanted.sorted(by: { $0.key < $1.key }) where sentOptions[key] != value {
            transport?.send("setoption name \(key) value \(value)")
            sentOptions[key] = value
        }
        let moves = job.request.moves.map(\.uci).joined(separator: " ")
        transport?.send("position fen \(job.request.start.fen)" + (moves.isEmpty ? "" : " moves \(moves)"))
        transport?.send("go \(job.request.limits)")
        state = .searching
    }

    private func receive(_ line: String) {
        if line.hasPrefix("id name ") {
            name = String(line.dropFirst(8)); onNameChange?(name!)
        } else if line == "uciok" {
            transport?.send("isready")
        } else if line == "readyok", state == .starting {
            beginPending()
        } else if line.hasPrefix("bestmove") {
            let job = running, wasStopped = state == .stopping
            running = nil
            state = .idle
            if !wasStopped, let job {
                crashes = 0
                let words = line.split(separator: " ")
                job.onDone(words.count > 1 ? Move(uci: words[1]) : nil)
            }
            if state == .idle { beginPending() }
        } else if state == .searching, let job = running, let info = InfoLine(line) {
            partial[info.multiPV] = info
            // Publish only when every line has reached the same depth, so they can be compared.
            let count = min(job.request.multiPV, job.request.position.legalMoves().count)
            let lines = (1...max(count, 1)).compactMap { partial[$0] }
            guard info.multiPV == count, lines.count == count, lines.allSatisfy({ $0.depth == info.depth }) else { return }
            let turn = job.request.position.turn
            job.onUpdate(Analysis(depth: info.depth, lines: lines.map { Line(score: $0.score(turn: turn), moves: $0.pv) }))
        }
    }

    private func exited() {
        let interrupted = pending ?? (state == .stopping ? nil : running)
        transport = nil; state = .off; running = nil
        crashes += 1
        guard crashes <= 3 else {
            pending = nil
            onFailure?("Stockfish keeps stopping. Open the Stockfish window to switch or update it.")
            return
        }
        pending = interrupted
        start()
    }
}
