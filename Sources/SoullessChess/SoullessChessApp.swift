import AppKit
import ChessCore
import SwiftUI

@main
struct SoullessChessApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = GameModel()

    var body: some Scene {
        Window("Soulless Chess", id: "main") {
            ContentView().environment(model)
                .onAppear { delegate.model = model }
        }
        .defaultSize(width: 1120, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Game") { model.newGame() }.keyboardShortcut("n")
                Button("Load FEN or PGN…") { model.showLoad = true }.keyboardShortcut("o").disabled(model.isEditing)
                Button("Edit Position") { model.beginEditing() }.keyboardShortcut("e").disabled(model.isEditing)
                Button("Reset") { model.reset() }.keyboardShortcut("r").disabled(model.isEditing)
            }
            CommandGroup(after: .pasteboard) {
                Button("Copy FEN") { copy(model.game.position.fen) }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Copy PGN") { copy(model.game.pgn) }.keyboardShortcut("c", modifiers: [.command, .option])
            }
            CommandGroup(after: .appInfo) {
                Button("Update Stockfish…") { model.showEngine = true }
            }
            CommandGroup(before: .toolbar) {
                Button("Flip Board") { model.flipped.toggle() }.keyboardShortcut("f")
                Toggle("Suggested Moves", isOn: $model.showSuggestions).keyboardShortcut("s")
                Toggle("Evaluation Bar", isOn: $model.showEvalBar)
                Toggle("Move Ratings", isOn: $model.showRatings)
                Divider()
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: GameModel?
    private var keys: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Arrow keys step through the game, unless a sheet, text field or slider needs them.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let model = self?.model, let window = event.window, window.isKeyWindow, !window.isSheet, window.attachedSheet == nil,
                  !(window.firstResponder is NSText), !(window.firstResponder is NSSlider),
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            switch event.keyCode {
            case 123: model.step(-1)
            case 124: model.step(1)
            case 126: model.go(to: 0)
            case 125: model.go(to: model.game.nodes.count - 1)
            default: return event
            }
            return nil
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { model?.shutDown() }
}

struct ContentView: View {
    @Environment(GameModel.self) private var model
    private let panelWidth: CGFloat = 340, gap: CGFloat = 14, barWidth: CGFloat = 28

    var body: some View {
        @Bindable var model = model
        GeometryReader { geo in
            let bar = model.showEvalBar ? barWidth + 8 : 0
            // Whole pixels per square keep the board's edges crisp.
            let board = (max(320, min(geo.size.height - gap * 2, geo.size.width - panelWidth - bar - gap * 3)) / 8).rounded(.down) * 8
            HStack(alignment: .center, spacing: gap) {
                HStack(spacing: 8) {
                    if model.showEvalBar { EvalBar().frame(width: barWidth, height: board).opacity(model.isEditing ? 0.25 : 1) }
                    BoardView(size: board)
                }
                .frame(maxWidth: .infinity)
                Group { if model.isEditing { EditorPanel() } else { SidePanel() } }
                    .frame(width: panelWidth, height: board)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(gap)
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay(alignment: .topLeading) { DraggedPiece() }
            .coordinateSpace(.named("root"))
        }
        .frame(minWidth: 860, minHeight: 600)
        .background(Theme.background)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.showLoad) { LoadSheet().foregroundStyle(Theme.text) }
        .sheet(isPresented: $model.showEngine) { EngineSheet().foregroundStyle(Theme.text) }
        .toolbar {
            Button { model.flipped.toggle() } label: { Label("Flip board", systemImage: "arrow.up.arrow.down") }
                .help("Flip board (⌘F)")
        }
    }
}

/// The piece under the pointer, drawn above everything so it can travel between the palette and the board.
private struct DraggedPiece: View {
    @Environment(GameModel.self) private var model
    var body: some View {
        if let drag = model.drag {
            let size = model.boardFrame.width / 8 * 1.08
            PieceImage(piece: drag.piece).frame(width: size, height: size)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 4)
                .position(drag.location).allowsHitTesting(false)
        }
    }
}
