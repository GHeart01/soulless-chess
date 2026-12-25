#if os(macOS)
import Foundation

/// Runs an engine as a separate program.
public final class ProcessTransport: EngineTransport {
    public var onLine: ((String) -> Void)?
    public var onExit: (() -> Void)?
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private var buffer = Data()

    public init(executable: URL) { process.executableURL = executable }

    public func start() throws {
        // Writing to an engine that has just died should fail quietly, not end the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.receive(data) }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.onExit?() }
        }
        try process.run()
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...end)
            onLine?(line.trimmingCharacters(in: .whitespaces))
        }
    }

    public func send(_ line: String) {
        try? input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    public func stop() {
        onLine = nil; onExit = nil
        send("quit")
        if process.isRunning { process.terminate() }
    }

    deinit { if process.isRunning { process.terminate() } }
}
#endif
