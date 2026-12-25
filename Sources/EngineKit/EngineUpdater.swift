#if os(macOS)
import ChessCore
import CryptoKit
import Foundation

/// A Stockfish version such as 19 or 18.1.
public struct EngineVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let parts: [Int]
    /// Accepts “sf_19”, “Stockfish 18.1” or “19”.
    public init?(_ text: String) {
        guard let last = text.split(whereSeparator: { $0 == " " || $0 == "_" }).last else { return nil }
        let parts = last.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, !parts.contains(nil) else { return nil }
        self.parts = parts.compactMap { $0 }
    }
    public var description: String { parts.map(String.init).joined(separator: ".") }
    public static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

public struct EngineRelease: Sendable, Equatable {
    public let version: EngineVersion
    public let published: Date?
    public let download: URL
    public let size: Int
    public let sha256: String
}

/// Finds, checks and installs official Stockfish releases. The engine inside the app is never touched.
public struct EngineUpdater: Sendable {
    public static let latestRelease = URL(string: "https://api.github.com/repos/official-stockfish/Stockfish/releases/latest")!

    public let folder: URL
    public let builtIn: URL
    let releaseURL: URL
    let downloadPrefix: String

    public init(folder: URL, builtIn: URL, releaseURL: URL = latestRelease,
                downloadPrefix: String = "https://github.com/official-stockfish/Stockfish/releases/download/") {
        self.folder = folder; self.builtIn = builtIn
        self.releaseURL = releaseURL; self.downloadPrefix = downloadPrefix
    }

    private var choice: URL { folder.appendingPathComponent("active-version") }
    private func path(_ v: EngineVersion) -> URL {
        folder.appendingPathComponent(v.description).appendingPathComponent("stockfish")
    }

    /// The downloaded version in use, or nil when using the built-in engine.
    public var downloadedVersion: EngineVersion? {
        guard let text = try? String(contentsOf: choice, encoding: .utf8), let v = EngineVersion(text),
              FileManager.default.isExecutableFile(atPath: path(v).path) else { return nil }
        return v
    }
    public var activeEngine: URL { downloadedVersion.map(path) ?? builtIn }

    public func useBuiltIn() throws {
        if FileManager.default.fileExists(atPath: choice.path) { try FileManager.default.removeItem(at: choice) }
    }

    // MARK: Checking

    public func latest() async throws -> EngineRelease {
        var request = URLRequest(url: releaseURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw ChessError(status == 403 || status == 429
                ? "GitHub is limiting requests right now. Try again in an hour."
                : "GitHub answered with an error (\(status)).")
        }
        return try parse(data)
    }

    func parse(_ data: Data) throws -> EngineRelease {
        struct Release: Decodable {
            struct Asset: Decodable { let name: String, size: Int, digest: String?, browser_download_url: URL }
            let tag_name: String, published_at: String?, assets: [Asset]
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard let version = EngineVersion(release.tag_name) else {
            throw ChessError("Couldn't read the version “\(release.tag_name)”.")
        }
        #if arch(arm64)
        let builds = ["universal", "apple-silicon", "arm64"]
        #else
        let builds = ["universal", "x86-64"]
        #endif
        let mac = release.assets.filter { $0.name.contains("macos") && ($0.name.hasSuffix(".tar.gz") || $0.name.hasSuffix(".tar")) }
        guard let asset = builds.lazy.compactMap({ b in mac.first { $0.name.contains(b) } }).first else {
            throw ChessError("Stockfish \(version) has no download for this Mac.")
        }
        guard asset.browser_download_url.absoluteString.hasPrefix(downloadPrefix) else {
            throw ChessError("The download isn't on Stockfish's official page, so it was refused.")
        }
        guard let digest = asset.digest, digest.hasPrefix("sha256:") else {
            throw ChessError("GitHub gives no checksum for this download, so it can't be verified.")
        }
        return EngineRelease(version: version, published: release.published_at.flatMap { ISO8601DateFormatter().date(from: $0) },
                             download: asset.browser_download_url, size: asset.size, sha256: String(digest.dropFirst(7)))
    }

    // MARK: Installing

    public func install(_ release: EngineRelease, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("stockfish-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }

        let archive = work.appendingPathComponent("download.tar.gz")
        try await Download.run(release.download, to: archive, progress: progress)
        guard try Self.sha256(of: archive) == release.sha256.lowercased() else {
            throw ChessError("The download doesn't match its published checksum, so it was thrown away.")
        }

        // Copy out only the program, by content, so nothing else in the archive reaches the disk.
        let names = String(decoding: try await Self.tar(["-tf", archive.path]), as: UTF8.self).split(separator: "\n")
        guard let member = names.first(where: { $0.range(of: #"^stockfish/stockfish-macos[^/]*$"#, options: .regularExpression) != nil }) else {
            throw ChessError("The download doesn't contain a Mac version of Stockfish.")
        }
        let candidate = work.appendingPathComponent("stockfish")
        try await Self.tar(["-xOf", archive.path, String(member)], output: candidate)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: candidate.path)
        try await Self.test(candidate, expecting: release.version)

        let home = path(release.version).deletingLastPathComponent()
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        if files.fileExists(atPath: path(release.version).path) {
            _ = try files.replaceItemAt(path(release.version), withItemAt: candidate)
        } else {
            try files.moveItem(at: candidate, to: path(release.version))
        }
        let previous = downloadedVersion
        try release.version.description.write(to: choice, atomically: true, encoding: .utf8)
        // Engines are over 100 MB each, so keep only this one and the one before it.
        for item in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            if let v = EngineVersion(item.lastPathComponent), v != release.version, v != previous { try? files.removeItem(at: item) }
        }
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    private static func tar(_ arguments: [String], output: URL? = nil) async throws -> Data {
        try await Task.detached {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            process.arguments = arguments
            process.standardError = FileHandle.nullDevice
            if let output {
                FileManager.default.createFile(atPath: output.path, contents: nil)
                process.standardOutput = try FileHandle(forWritingTo: output)
            } else { process.standardOutput = pipe }
            try process.run()
            let data = output == nil ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw ChessError("The download couldn't be unpacked.") }
            return data
        }.value
    }

    /// Runs a tiny search to prove the engine works on this Mac before it replaces anything.
    static func test(_ engine: URL, expecting version: EngineVersion) async throws {
        let text = try await Task.detached { () throws -> String in
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = engine
            process.standardInput = input; process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { throw ChessError("The new Stockfish can't run on this Mac.") }
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) { if process.isRunning { process.terminate() } }
            try? input.fileHandleForWriting.write(contentsOf: Data("uci\nisready\nposition startpos\ngo depth 6\n".utf8))
            var data = Data()
            while true {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                data.append(chunk)
                if data.range(of: Data("bestmove".utf8)) != nil { break }
            }
            try? input.fileHandleForWriting.write(contentsOf: Data("quit\n".utf8))
            process.terminate()
            return String(decoding: data, as: UTF8.self)
        }.value
        let name = text.split(separator: "\n").first { $0.hasPrefix("id name ") }
        guard text.contains("uciok"), text.contains("bestmove"), let name, EngineVersion(String(name)) == version else {
            throw ChessError("The new Stockfish didn't pass its test, so the current one was kept.")
        }
    }
}

/// A file download that reports progress.
private final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let target: URL, progress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var moveError: Error?

    private init(target: URL, progress: @escaping @Sendable (Double) -> Void) { self.target = target; self.progress = progress }

    static func run(_ url: URL, to target: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let delegate = Download(target: target, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { delegate.continuation = $0; task.resume() }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
                    totalBytesWritten done: Int64, totalBytesExpectedToWrite total: Int64) {
        if total > 0 { progress(Double(done) / Double(total)) }
    }
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status != 200 {
            moveError = ChessError("The download failed (\(status))."); return
        }
        do { try FileManager.default.moveItem(at: file, to: target) } catch { moveError = error }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error ?? moveError { continuation?.resume(throwing: error) } else { continuation?.resume() }
        continuation = nil
    }
}
#endif
