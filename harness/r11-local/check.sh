#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cc -std=c11 -Wall -Wextra -Werror -I"$root/tweak/Sources" "$root/harness/r11-local/stamps.c" -o "$tmp/stamps"
"$tmp/stamps"
cc -std=c11 -Wall -Wextra -Werror -I"$root/tweak/Sources" "$root/harness/r11-local/lyrics-lock.c" -o "$tmp/lyrics-lock"
"$tmp/lyrics-lock"
c++ -std=c++17 -Wall -Wextra -Werror -I"$root/tweak/Sources" "$root/harness/r11-local/zip.cpp" "$root/tweak/Sources/Shared/LocalFiles/SGLocalZIP.cpp" -lz -o "$tmp/zip"
"$tmp/zip" "$tmp"
cmp "$tmp/audio" "$tmp/unpacked"
