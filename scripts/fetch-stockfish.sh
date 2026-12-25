#!/bin/bash
# Downloads the latest official Stockfish for macOS into Vendor/, checking GitHub's SHA-256 digest.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
curl -fsSL https://api.github.com/repos/official-stockfish/Stockfish/releases/latest -o "$tmp/release.json"
i=0; url=""; digest=""
while name=$(plutil -extract "assets.$i.name" raw "$tmp/release.json" 2>/dev/null); do
  if [[ $name == *macos*universal*.tar.gz ]]; then
    url=$(plutil -extract "assets.$i.browser_download_url" raw "$tmp/release.json")
    digest=$(plutil -extract "assets.$i.digest" raw "$tmp/release.json"); break
  fi
  i=$((i+1))
done
[[ -n $url && $digest == sha256:* ]] || { echo "No verifiable macOS build found" >&2; exit 1; }
curl -fL "$url" -o "$tmp/sf.tar.gz"
echo "${digest#sha256:}  $tmp/sf.tar.gz" | shasum -a 256 -c -
member=$(tar -tzf "$tmp/sf.tar.gz" | grep -E '^stockfish/stockfish-macos[^/]*$' | head -1)
mkdir -p Vendor
tar -xzOf "$tmp/sf.tar.gz" "$member" > Vendor/stockfish
tar -xzOf "$tmp/sf.tar.gz" stockfish/Copying.txt > Vendor/Stockfish-LICENSE.txt
chmod 755 Vendor/stockfish
echo quit | Vendor/stockfish
