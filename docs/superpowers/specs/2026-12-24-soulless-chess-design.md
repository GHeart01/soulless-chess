# Soulless Chess: design

**Why:** try out moves and strategies against Stockfish and see why a move works.
Mac first; iPhone possibly later.

## What it does
- Board: drag or click to move, legal-move dots, last-move highlight, flip.
- Edit mode: put any piece anywhere, choose the side to move. The position is checked before
  it reaches Stockfish, which can crash on impossible positions.
- Indicators: evaluation bar, and move badges (Brilliant to Blunder) based on lost winning
  chances. These approximate chess.com; its exact formula is not public.
- Suggestions toggle: arrows plus the top three lines.
- Back/forward (buttons and arrow keys), reset to the starting position in use.
  A different move after going back replaces the later moves.
- Optional opponent: Stockfish plays White or Black at a chosen Elo.
- Load a FEN or PGN; copy either out.
- Stockfish updater (below).

## Stockfish updater
- Opening the Stockfish window checks the official GitHub release. Nothing downloads until
  the user clicks Update.
- The download must match GitHub's SHA-256 digest. Only the executable is extracted, and it
  must pass a short test search before it is used.
- Installs to `~/Library/Application Support/Soulless Chess/Engines/<version>`. The engine in
  the app is never modified, and the user can switch back to it.

## Approaches considered
1. **Separate engine process (chosen):** the standard UCI setup, and the only one that lets the
   app update Stockfish without a new build of the app.
2. Compile Stockfish into the app: needed on iPhone, but can't be updated in-app.
3. Web UI in a wrapper: faster to start, less native.

## Constraints
- App Sandbox is off, since the updater runs a program it downloaded. So no Mac App Store.
- Stockfish and the pieces are GPL: distributing the app means releasing its source under GPL.
- iPhone: `ChessCore` and the engine protocol carry over. `ProcessTransport` and the updater
  don't; Stockfish would be compiled in and updated with app releases.
- `Vendor/stockfish` is over GitHub's 100 MB limit, so it is fetched by a script, not committed.

## Structure
`ChessCore` (rules, notation, history) → `EngineKit` (UCI, ratings, updater) → `SoullessChess` (SwiftUI).
Two engine processes: full strength for analysis, limited strength for the opponent.
