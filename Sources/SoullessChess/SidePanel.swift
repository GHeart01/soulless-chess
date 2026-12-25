import ChessCore
import EngineKit
import SwiftUI

struct PanelButton: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 32)
            .foregroundStyle(prominent ? Color(hex: 0x231A06) : Theme.text)
            .background(prominent ? Theme.accent : Theme.raised, in: RoundedRectangle(cornerRadius: 6))
            .brightness(configuration.isPressed ? -0.08 : 0)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

struct SidePanel: View {
    @Environment(GameModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 0) {
            header.padding(14)
            Divider()
            status.padding(14)
            if model.showSuggestions { lines.padding(.horizontal, 14).padding(.bottom, 12) }
            Divider()
            MoveList()
            Divider()
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    nav("backward.end.fill", "First position (↑)", model.game.index > 0) { model.go(to: 0) }
                    nav("chevron.left", "Back (←)", model.game.index > 0) { model.step(-1) }
                    nav("chevron.right", "Forward (→)", !model.game.isAtEnd) { model.step(1) }
                    nav("forward.end.fill", "Latest position (↓)", !model.game.isAtEnd) { model.go(to: model.game.nodes.count - 1) }
                }
                HStack(spacing: 6) {
                    Button("Reset") { model.reset() }.help("Back to this game's starting position (⌘R)")
                    if model.hasCustomStart { Button("New game") { model.newGame() }.help("The usual starting position (⌘N)") }
                    Button("Edit") { model.beginEditing() }.help("Place pieces anywhere")
                    Button("Load") { model.showLoad = true }.help("Paste a FEN or PGN (⌘O)")
                }
                .buttonStyle(PanelButton())
            }
            .padding(14)
            Divider()
            opponent.padding(14)
        }
        .toggleStyle(.switch).controlSize(.small)
    }

    private func nav(_ icon: String, _ help: String, _ enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .buttonStyle(PanelButton()).disabled(!enabled).help(help).accessibilityLabel(help)
    }

    private var header: some View {
        @Bindable var model = model
        return HStack {
            Button { model.showEngine = true } label: {
                HStack(spacing: 5) {
                    Text(model.engineName).font(.system(size: 14, weight: .semibold))
                    Image(systemName: "arrow.down.circle").foregroundStyle(Theme.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Update Stockfish")
            if let depth = model.info.analysis?.depth {
                Text("depth \(depth)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
            }
            Spacer()
            Toggle("Suggestions", isOn: $model.showSuggestions).font(.system(size: 12))
        }
    }

    private var status: some View {
        HStack(spacing: 10) {
            if let problem = model.engineProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.accent)
            } else if let outcome = model.info.outcome {
                Label(outcome.text, systemImage: "flag.checkered").fontWeight(.semibold)
            } else if let c = model.comment {
                Badge(rating: c.rating, size: 22)
                Text(c.text)
            } else {
                Circle().fill(model.position.turn == .white ? Theme.evalWhite : .black)
                    .overlay(Circle().strokeBorder(Theme.muted, lineWidth: 1)).frame(width: 14, height: 14)
                Text(model.isThinking ? "Stockfish is thinking…" : "\(model.position.turn.name) to move")
            }
            Spacer(minLength: 0)
            if model.isThinking { ProgressView().controlSize(.small).help("Stockfish is thinking").accessibilityLabel("Stockfish is thinking") }
            if let score = model.score(at: model.game.index) {
                Text(score.text).font(.system(size: 17, weight: .bold)).monospacedDigit()
            }
        }
        .font(.system(size: 13))
        .frame(minHeight: 34)
    }

    private var lines: some View {
        VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                let all = model.info.outcome == nil ? model.info.analysis?.lines ?? [] : []
                if i < all.count, let first = all[i].moves.first {
                    Button { model.play(first) } label: {
                        HStack(spacing: 8) {
                            Text(all[i].score.text).fontWeight(.bold).monospacedDigit()
                                .foregroundStyle(all[i].score.whiteWinPercent >= 50 ? Theme.evalBlack : Theme.evalWhite)
                                .frame(width: 46, height: 20)
                                .background(all[i].score.whiteWinPercent >= 50 ? Theme.evalWhite : .black, in: RoundedRectangle(cornerRadius: 4))
                            Text(notation(all[i])).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Play \(model.position.san(first))")
                } else {
                    Color.clear.frame(height: 20)
                }
            }
        }
        .font(.system(size: 12))
    }

    private func notation(_ line: Line) -> String {
        var p = model.position, out: [String] = []
        for (i, m) in line.moves.prefix(8).enumerated() {
            guard p.legalMoves(from: m.from).contains(m) else { break }
            let number = p.turn == .white ? "\(p.fullmoveNumber). " : i == 0 ? "\(p.fullmoveNumber)... " : ""
            out.append(number + p.san(m))
            p = p.playing(m)
        }
        return out.joined(separator: " ")
    }

    private var opponent: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Stockfish plays")
                Spacer()
                Picker("Stockfish plays", selection: $model.opponent) {
                    Text("Off").tag(PieceColor?.none)
                    Text("White").tag(PieceColor?.some(.white))
                    Text("Black").tag(PieceColor?.some(.black))
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 170)
            }
            HStack {
                Text("Thinking time")
                Spacer()
                Picker("Thinking time", selection: $model.thinkingTime) {
                    ForEach([3, 5, 10, 20, 30], id: \.self) { Text("\($0)s").tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 200)
            }
            .help("How long Stockfish may spend on each position")
            if model.opponent != nil {
                HStack {
                    Slider(value: $model.elo, in: 1400...GameModel.fullStrength, step: 100).accessibilityLabel("Strength")
                    Text(model.elo >= GameModel.fullStrength ? "Full strength" : "Elo " + String(Int(model.elo)))
                        .monospacedDigit().foregroundStyle(Theme.muted).frame(width: 84, alignment: .trailing)
                }
            }
        }
        .font(.system(size: 13))
    }
}

struct MoveList: View {
    @Environment(GameModel.self) private var model
    private struct Row: Identifiable { let id: Int; var white: Int?; var black: Int? }

    private var rows: [Row] {
        var rows: [Row] = []
        for i in model.game.nodes.indices.dropFirst() {
            let before = model.game.nodes[i - 1].position
            if before.turn == .white { rows.append(Row(id: before.fullmoveNumber, white: i)) }
            else if rows.isEmpty { rows.append(Row(id: before.fullmoveNumber, black: i)) }
            else { rows[rows.count - 1].black = i }
        }
        return rows
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        HStack(spacing: 4) {
                            Text("\(row.id).").foregroundStyle(Theme.muted).monospacedDigit().frame(width: 34, alignment: .trailing)
                            cell(row.white); cell(row.black)
                        }
                        .id(row.id)
                    }
                }
                .padding(.vertical, 8).padding(.trailing, 10)
            }
            .overlay {
                if rows.isEmpty {
                    Text(model.isThinking ? "" : "Drag a piece to start").foregroundStyle(Theme.muted)
                }
            }
            .onChange(of: model.game.index) {
                let i = model.game.index
                if i > 0 { proxy.scrollTo(model.game.nodes[i - 1].position.fullmoveNumber) }
            }
        }
        .font(.system(size: 13))
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private func cell(_ index: Int?) -> some View {
        if let index {
            Button { model.go(to: index) } label: {
                HStack(spacing: 5) {
                    Text(model.game.nodes[index].san ?? "").fontWeight(.medium)
                    if model.showRatings, let rating = model.infos[index].rating { Badge(rating: rating, size: 14) }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7).frame(height: 26)
                .background(index == model.game.index ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).frame(maxWidth: .infinity)
        } else {
            Color.clear.frame(maxWidth: .infinity).frame(height: 26)
        }
    }
}

struct EditorPanel: View {
    @Environment(GameModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Edit position").font(.system(size: 17, weight: .semibold))
                Text("Drag pieces anywhere, or off the board to remove them. Click a piece below to place several.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 6) { ForEach(PieceColor.allCases, id: \.self) { palette($0) } }
            Picker("To move", selection: Binding(get: { model.position.turn }, set: { v in model.edit { $0.turn = v } })) {
                ForEach(PieceColor.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 8) {
                Text("Castling allowed").font(.system(size: 13))
                HStack { castle("White O-O", .whiteKing); Spacer(); castle("White O-O-O", .whiteQueen) }
                HStack { castle("Black O-O", .blackKing); Spacer(); castle("Black O-O-O", .blackQueen) }
            }
            HStack(spacing: 6) {
                Button("Clear board") { model.edit { $0.board = Array(repeating: nil, count: 64) } }
                Button("Starting position") { model.edit { $0 = .start }; model.editor?.castling = .all }
            }
            .buttonStyle(PanelButton())
            Spacer()
            if let error = model.editor?.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(Theme.accent)
            }
            HStack(spacing: 6) {
                Button("Cancel") { model.cancelEditing() }.buttonStyle(PanelButton()).keyboardShortcut(.cancelAction)
                Button("Use position") { model.finishEditing() }.buttonStyle(PanelButton(prominent: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }

    private func palette(_ color: PieceColor) -> some View {
        HStack(spacing: 6) {
            ForEach([PieceKind.king, .queen, .rook, .bishop, .knight, .pawn], id: \.self) { kind in
                let piece = Piece(color, kind), isBrush = model.editor?.brush == piece
                PieceImage(piece: piece)
                    .padding(3).aspectRatio(1, contentMode: .fit).frame(maxWidth: .infinity)
                    .background(isBrush ? Theme.accent : Theme.darkSquare, in: RoundedRectangle(cornerRadius: 6))
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("root"))
                        .onChanged { g in
                            if hypot(g.translation.width, g.translation.height) > 3 {
                                model.editor?.brush = nil
                                model.drag = .init(piece: piece, from: nil, location: g.location)
                            }
                        }
                        .onEnded { g in
                            if model.drag != nil { model.pointerEnded(start: g.startLocation, now: g.location) }
                            else { model.editor?.brush = isBrush ? nil : piece }
                        })
                    .accessibilityAddTraits(isBrush ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { model.editor?.brush = isBrush ? nil : piece }
            }
        }
    }

    private func castle(_ label: String, _ right: CastlingRights) -> some View {
        Toggle(label, isOn: Binding(
            get: { model.editor?.castling.contains(right) ?? false },
            set: { on in if on { model.editor?.castling.insert(right) } else { model.editor?.castling.remove(right) } }))
            .toggleStyle(.checkbox).font(.system(size: 12))
    }
}
