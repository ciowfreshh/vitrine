#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TAGLIB="$(cd "$1" && pwd)"
DIR="$(mktemp -d)"
trap 'rm -rf "$DIR"' EXIT
clang++ -std=c++17 -O2 -I"$TAGLIB/include" -I"$ROOT/tweak/Sources/Shared/LocalFiles" -DTAGLIB_STATIC \
  "$ROOT/harness/local-metadata/main.cpp" "$ROOT/tweak/Sources/Shared/LocalFiles/SGLocalTagIO.cpp" \
  "$TAGLIB/lib/libtag.a" -o "$DIR/metadata-test"
ffmpeg -v error -f lavfi -i 'color=c=blue:s=128x128' -frames:v 1 "$DIR/cover.jpg"
for ext in mp3 m4a flac wav; do
  ffmpeg -v error -f lavfi -i 'sine=frequency=440:duration=2' -ar 44100 -ac 2 "$DIR/test.$ext"
  ffmpeg -v error -i "$DIR/test.$ext" -map 0:a:0 -f hash -hash sha256 "$DIR/before"
  "$DIR/metadata-test" "$DIR/test.$ext" "$DIR/cover.jpg"
  ffmpeg -v error -i "$DIR/test.$ext" -map 0:a:0 -f hash -hash sha256 "$DIR/after"
  cmp "$DIR/before" "$DIR/after"
  rm "$DIR/before" "$DIR/after"
done
echo "PASS metadata writing and decoded audio integrity"
