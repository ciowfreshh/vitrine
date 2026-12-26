#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
bash harness/r11-local/check.sh
bash harness/r12/check.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
src=tweak/Sources
for rev in r13 r16; do
    cc -std=c11 -Wall -Wextra -Werror -I"$src" "harness/$rev/policy.c" -lm -o "$tmp/policy"
    "$tmp/policy"
done
if [ "$(uname -s)" = Darwin ]; then
  lsdir="$src/Shared/LyricsSources"
  for file in harness/r13/model.m "$lsdir"/SGPersonalModel.m; do
    xcrun --sdk macosx clang -fobjc-arc -fblocks -I"$src" -Wall -Werror -Wno-incompatible-pointer-types -c "$file" -o "$tmp/$(basename "$file").o"
  done
  xcrun --sdk macosx clang++ -fobjc-arc -std=c++17 -I"$src" -c "$lsdir"/SGPersonalArchive.mm -o "$tmp/zip.o"
  xcrun --sdk macosx clang++ -std=c++17 "$src"/Shared/LocalFiles/SGLocalZIP.cpp "$tmp"/*.o -framework Foundation -lz -o "$tmp/model"
  "$tmp/model"
fi
