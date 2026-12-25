import ChessCore
import EngineKit
import SwiftUI

struct LoadSheet: View {
    @Environment(GameModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Load a position or game").font(.title3.weight(.semibold))
            Text("Paste a FEN (one position) or a PGN (a whole game). Lichess and chess.com both export these.")
                .foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text)
                .font(.system(size: 13, design: .monospaced)).scrollContentBackground(.hidden)
                .padding(8).background(Theme.background, in: RoundedRectangle(cornerRadius: 6)).frame(height: 170)
                .accessibilityLabel("FEN or PGN")
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.accent) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Load") {
                    do {
                        var game = try Game(text: text)
                        game.go(to: game.nodes.count - 1)
                        model.load(game)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(width: 460).background(Theme.panel)
    }
}

struct EngineSheet: View {
    private enum Phase { case checking, current(EngineRelease), available(EngineRelease), installing(EngineRelease), failed(String) }

    @Environment(GameModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.checking
    @State private var progress = 0.0
    @State private var task: Task<Void, Never>?
    @State private var usesDownload = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Stockfish").font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 3) {
                Text("In use: \(model.engineName)").fontWeight(.medium)
                Text(usesDownload ? "Downloaded update" : "Built into the app").foregroundStyle(Theme.muted)
            }
            Group {
                switch phase {
                case .checking:
                    HStack { ProgressView().controlSize(.small); Text("Checking for updates…") }
                case .current(let release):
                    Label("Stockfish \(release.version.description) is the latest version.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color(hex: 0x8FC161))
                case .available(let release):
                    Text("Stockfish \(release.version.description) is available (\(release.size / 1_000_000) MB"
                         + (release.published.map { ", released \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "") + ").")
                case .installing(let release):
                    VStack(alignment: .leading, spacing: 6) {
                        Text(progress < 1 ? "Downloading Stockfish \(release.version.description)…" : "Checking the download…")
                        ProgressView(value: progress)
                    }
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.accent)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            Text("Updates come from Stockfish’s official GitHub page, and are verified and tested before use.")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                if usesDownload, !isInstalling { Button("Use built-in version") { switchBack() } }
                Spacer()
                Button(isInstalling ? "Cancel" : "Close") { dismiss() }.keyboardShortcut(.cancelAction)
                switch phase {
                case .available(let release): Button("Update") { install(release) }.keyboardShortcut(.defaultAction)
                case .failed, .current: Button("Check again") { check() }
                default: EmptyView()
                }
            }
        }
        .padding(20).frame(width: 420).background(Theme.panel)
        .onAppear { usesDownload = model.updater.downloadedVersion != nil; check() }
        .onDisappear { task?.cancel() }
    }

    private var isInstalling: Bool { if case .installing = phase { true } else { false } }

    private func check() {
        phase = .checking
        task = Task {
            do {
                let release = try await model.updater.latest()
                let current = EngineVersion(model.engineName)
                phase = current.map { $0 >= release.version } ?? false ? .current(release) : .available(release)
            } catch { fail(error) }
        }
    }

    private func install(_ release: EngineRelease) {
        progress = 0
        phase = .installing(release)
        task = Task {
            do {
                try await model.updater.install(release) { value in Task { @MainActor in progress = value } }
                model.restartEngines()
                usesDownload = true
                phase = .current(release)
            } catch { fail(error) }
        }
    }

    private func switchBack() {
        do {
            try model.updater.useBuiltIn()
            usesDownload = false
            model.restartEngines()
            // Let the engine report its name before comparing versions again.
            phase = .checking
            task = Task { try? await Task.sleep(for: .seconds(1)); check() }
        } catch { fail(error) }
    }

    private func fail(_ error: Error) {
        if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
        phase = .failed((error as? URLError)?.code == .notConnectedToInternet
            ? "You're offline. Stockfish still works; connect to check for updates." : error.localizedDescription)
    }
}
