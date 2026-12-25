#!/bin/bash
# Builds "build/Soulless Chess.app", with Stockfish inside.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -x Vendor/stockfish ]] || scripts/fetch-stockfish.sh
version=$(echo quit | Vendor/stockfish | sed -nE '1s/^Stockfish ([0-9.]+).*/\1/p')
swift build -c release --product SoullessChess
app="build/Soulless Chess.app"
rm -rf "$app"
mkdir -p "$app/Contents/"{MacOS,Helpers,Resources}
cp "$(swift build -c release --show-bin-path)/SoullessChess" "$app/Contents/MacOS/"
cp Vendor/stockfish "$app/Contents/Helpers/"
cp -R Resources/Pieces "$app/Contents/Resources/"
cp Vendor/Stockfish-LICENSE.txt "$app/Contents/Resources/"
if [[ ! -f build/AppIcon.icns ]]; then
  swift scripts/make-icon.swift Resources/Pieces/wN.svg build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SoullessChess</string>
<key>CFBundleIdentifier</key><string>local.soulless-chess</string>
<key>CFBundleName</key><string>Soulless Chess</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.board-games</string>
<key>NSHighResolutionCapable</key><true/>
<key>StockfishVersion</key><string>$version</string>
</dict></plist>
PLIST
codesign --force --sign - "$app/Contents/Helpers/stockfish"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app with Stockfish $version"
