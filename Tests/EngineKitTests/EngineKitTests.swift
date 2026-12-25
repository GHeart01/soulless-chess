import ChessCore
import XCTest
@testable import EngineKit

let engineURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../Vendor/stockfish").standardizedFileURL
let puzzle = try! Position(fen: "r1bqkb1r/pp3ppp/2p1pn2/3N4/2P2Q2/8/PPPB1PPP/R3K1NR w KQkq - 2 11")

final class FakeTransport: EngineTransport {
    var onLine: ((String) -> Void)?
    var onExit: (() -> Void)?
    var sent: [String] = []
    func start() throws {}
    func send(_ line: String) {
        sent.append(line)
        if line == "uci" { onLine?("id name Stockfish 19"); onLine?("uciok") }
        if line == "isready" { onLine?("readyok") }
    }
    func stop() {}
}

@MainActor
final class EngineTests: XCTestCase {
    func request(_ p: Position, _ limits: String = "depth 12", multiPV: Int = 1) -> UCIEngine.Request {
        .init(start: p, moves: [], position: p, limits: limits, multiPV: multiPV)
    }

    func testParsing() {
        let info = InfoLine("info depth 22 seldepth 33 multipv 2 score cp 25 wdl 34 962 4 nodes 9 pv d5c3 d8d6")
        XCTAssertEqual(info?.multiPV, 2)
        XCTAssertEqual(info?.score(turn: .black), .centipawns(-25))
        XCTAssertEqual(InfoLine("info depth 3 score mate -2 pv e2e4")?.score(turn: .black), .mate(2))
        XCTAssertNil(InfoLine("info depth 9 score cp 5 lowerbound pv e2e4"))
        XCTAssertNil(InfoLine("info string NNUE evaluation"))
        XCTAssertNil(InfoLine("info depth 0 score mate 0"))
        XCTAssertEqual([4, -4, 6, -120].map { Score.centipawns($0).text }, ["0.0", "0.0", "+0.1", "-1.2"])
    }

    func testNewSearchWaitsForTheOldOneAndIgnoresItsOutput() {
        let fake = FakeTransport()
        let engine = UCIEngine { fake }
        var first: [Analysis] = [], second: [Analysis] = [], firstDone = false, reply: Move?
        engine.search(request(.start), onUpdate: { first.append($0) }, onDone: { _ in firstDone = true })
        engine.search(request(puzzle), onUpdate: { second.append($0) }, onDone: { reply = $0 })
        XCTAssertEqual(fake.sent.last, "stop")
        fake.onLine?("info depth 5 multipv 1 score cp 30 pv e2e4")
        XCTAssertEqual(fake.sent.filter { $0.hasPrefix("go") }.count, 1)
        fake.onLine?("bestmove e2e4")
        XCTAssertEqual(fake.sent.filter { $0.hasPrefix("go") }.count, 2)
        fake.onLine?("info depth 6 multipv 1 score cp 690 pv d5c7")
        fake.onLine?("bestmove d5c7")
        XCTAssertTrue(first.isEmpty); XCTAssertFalse(firstDone)
        XCTAssertEqual(second.map(\.depth), [6]); XCTAssertEqual(reply?.uci, "d5c7")
    }

    func testCrashRestartsAndRepeatsTheSearch() {
        var made: [FakeTransport] = []
        let engine = UCIEngine { made.append(FakeTransport()); return made.last! }
        var failure: String?
        engine.onFailure = { failure = $0 }
        engine.search(request(puzzle)) { _ in }
        made[0].onExit?()
        XCTAssertEqual(made.count, 2)
        XCTAssertTrue(made[1].sent.contains { $0.hasPrefix("go") })
        for _ in 0..<5 { made.last!.onExit?() }
        XCTAssertNotNil(failure); XCTAssertEqual(made.count, 4)
    }

    func testRealEngineSolvesThePuzzle() async throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: engineURL.path))
        let engine = UCIEngine { ProcessTransport(executable: engineURL) }
        func analyse(_ p: Position) async -> Analysis {
            var latest: Analysis?
            await withCheckedContinuation { c in
                engine.search(request(p, "depth 14", multiPV: 3), onUpdate: { latest = $0 }) { _ in c.resume() }
            }
            return latest!
        }
        let before = await analyse(puzzle)
        XCTAssertEqual(before.best?.uci, "d5c7"); XCTAssertEqual(before.lines.count, 3)
        XCTAssertGreaterThan(before.score.whiteWinPercent, 85)
        func rate(_ uci: String) async -> MoveRating {
            let m = Move(uci: uci)!
            let after = await analyse(puzzle.playing(m))
            return .rate(m, in: puzzle, before: before, after: after.score)
        }
        let fork = await rate("d5c7"), retreat = await rate("d5c3"), queenDrop = await rate("f4f6")
        XCTAssertEqual(fork, .great); XCTAssertEqual(retreat, .blunder); XCTAssertEqual(queenDrop, .blunder)
        engine.shutDown()
    }

    func testBrilliantNeedsASacrifice() throws {
        // The queen takes a pawn on a square where the king can simply take it back.
        let p = try Position(fen: "6k1/5ppp/8/8/8/3Q4/8/4R1K1 w - - 0 1")
        let m = Move(uci: "d3h7")!
        let before = Analysis(depth: 9, lines: [Line(score: .centipawns(300), moves: [m]),
                                                Line(score: .centipawns(200), moves: [Move(uci: "d3d8")!])])
        XCTAssertEqual(MoveRating.rate(m, in: p, before: before, after: .centipawns(300)), .brilliant)
    }
}

final class UpdaterTests: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("updater-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A local “release” whose program is a small script speaking just enough UCI.
    func updater(tag: String = "sf_20", engineName: String = "Stockfish 20", digest: String? = nil,
                 prefix: String? = nil) throws -> EngineUpdater {
        let source = folder.appendingPathComponent("src/stockfish")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let script = source.appendingPathComponent("stockfish-macos-universal")
        try "#!/bin/sh\nwhile read l; do case \"$l\" in uci) echo 'id name \(engineName)'; echo uciok;; go*) echo 'bestmove e2e4';; quit) exit;; esac; done\n"
            .write(to: script, atomically: true, encoding: .utf8)
        let archive = folder.appendingPathComponent("stockfish-macos-universal.tar.gz")
        let tar = try Process.run(URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: ["-czf", archive.path, "-C", source.deletingLastPathComponent().path, "stockfish"])
        tar.waitUntilExit()
        let sum = try digest ?? EngineUpdater.sha256(of: archive)
        let json = folder.appendingPathComponent("release.json")
        try """
        {"tag_name":"\(tag)","published_at":"2027-01-01T00:00:00Z","assets":[
        {"name":"stockfish-linux-arm64-universal.tar.gz","size":1,"digest":"sha256:0","browser_download_url":"https://example.com/x"},
        {"name":"stockfish-macos-universal.tar.gz","size":1,"digest":"sha256:\(sum)","browser_download_url":"\(archive.absoluteString)"}]}
        """.write(to: json, atomically: true, encoding: .utf8)
        return EngineUpdater(folder: folder.appendingPathComponent("Engines"), builtIn: URL(fileURLWithPath: "/built-in"),
                             releaseURL: json, downloadPrefix: prefix ?? "file://")
    }

    func testVersions() {
        XCTAssertEqual(EngineVersion("sf_19"), EngineVersion("Stockfish 19"))
        XCTAssertLessThan(EngineVersion("sf_18.1")!, EngineVersion("sf_19")!)
        XCTAssertLessThan(EngineVersion("sf_19")!, EngineVersion("sf_19.1")!)
        XCTAssertNil(EngineVersion("stockfish-dev-20261201-abc"))
    }

    func testInstallThenSwitchBack() async throws {
        let u = try updater()
        XCTAssertEqual(u.activeEngine.path, "/built-in")
        try await u.install(try await u.latest())
        XCTAssertEqual(u.downloadedVersion?.description, "20")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: u.activeEngine.path))
        try u.useBuiltIn()
        XCTAssertEqual(u.activeEngine.path, "/built-in")
    }

    /// Downloads the real release (80 MB), so it only runs when asked: SOULLESS_LIVE=1 swift test
    func testLiveInstallFromGitHub() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SOULLESS_LIVE"] != nil)
        let u = EngineUpdater(folder: folder.appendingPathComponent("Engines"), builtIn: engineURL)
        let release = try await u.latest()
        try await u.install(release)
        XCTAssertEqual(u.downloadedVersion, release.version)
    }

    func expectRefusal(_ u: EngineUpdater, _ words: String) async {
        do {
            try await u.install(try await u.latest()); XCTFail("should have been refused")
        } catch { XCTAssertTrue(error.localizedDescription.contains(words), error.localizedDescription) }
        XCTAssertNil(u.downloadedVersion)
    }
    func testWrongChecksumIsRefused() async throws {
        await expectRefusal(try updater(digest: String(repeating: "0", count: 64)), "checksum")
    }
    func testWrongEngineIsRefused() async throws {
        await expectRefusal(try updater(engineName: "Stockfish 3"), "test")
    }
    func testUnofficialDownloadIsRefused() async throws {
        await expectRefusal(try updater(prefix: "https://github.com/official-stockfish/"), "official")
    }
}
