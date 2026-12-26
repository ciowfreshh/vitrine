#!/bin/bash
set -eu
src="$1"
out="$CHECKS/$src"
mkdir -p "$(dirname "$out")"
input="$src"
extra=(-fobjc-arc)
compiler=clang
case "$src" in
    *.x)
        input="$out.m"
        perl theos/bin/logos.pl -c generator=internal "$src" > "$input"
        ;;
    *.mm) compiler=clang++; extra+=(-std=c++17) ;;
    *.cpp) compiler=clang++; extra=(-std=c++17 -fexceptions) ;;
esac
"$CLANG/$compiler" -fsyntax-only -ferror-limit=20 -target arm64-apple-ios16.0 -isysroot "$SDK" \
    -Itweak/Sources -I"$(dirname "$src")" -Itheos/include -Itheos/vendor/include -F"$FRAMEWORKS" \
    -Ivendor/taglib-ios/include -DTAGLIB_STATIC '-DSG_VERSION="1.0.0-beta.28"' -DSG_DRIVER=0 -DSG_FLAG_RESOURCE=1 \
    -Wall -Wno-unused-command-line-argument "${extra[@]}" "$input" > "$out.log" 2>&1 || { cat "$out.log"; exit 1; }
grep 'warning:' "$out.log" || true
