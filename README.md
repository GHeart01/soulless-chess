# Soulless Chess

A Mac app for trying out chess moves against Stockfish.

    scripts/build-app.sh      # builds "build/Soulless Chess.app"; fetches Stockfish the first time
    swift test --parallel     # SOULLESS_LIVE=1 also tests a real update download

`ChessCore` holds the rules and notation, `EngineKit` the Stockfish link, move ratings and updater,
and `SoullessChess` the interface. See `docs/superpowers/specs` for the design and iPhone notes.

## Licence

GPLv3 (see `LICENSE`). [Stockfish](https://github.com/official-stockfish/Stockfish) is GPLv3 and is downloaded
at build time, not stored here. The chess pieces are by Colin M.L. Burnett, GPLv2+.
