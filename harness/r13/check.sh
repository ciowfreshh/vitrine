#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
src=tweak/Sources
cc -std=c11 -Wall -Wextra -Werror -I"$src" harness/r13/policy.c -o "$tmp/policy"
"$tmp/policy"
python3 harness/r13/contracts.py
if [[ "$(uname -s)" = Darwin ]]; then
  lsdir="$src/Shared/LyricsSources"
  for file in harness/r13/model.m "$lsdir"/SGPersonalModel.m; do
    xcrun --sdk macosx clang -fobjc-arc -fblocks -I"$src" -Wall -Werror -Wno-incompatible-pointer-types -c "$file" -o "$tmp/$(basename "$file").o"
  done
  xcrun --sdk macosx clang++ -fobjc-arc -std=c++17 -I"$src" -c "$lsdir"/SGPersonalArchive.mm -o "$tmp/zip.o"
  xcrun --sdk macosx clang++ -std=c++17 "$src"/Shared/LocalFiles/SGLocalZIP.cpp "$tmp"/*.o -framework Foundation -lz -o "$tmp/model"
  "$tmp/model"
else
  echo "Foundation tests require macOS and run in the R13 build job."
fi
