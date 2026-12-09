#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
sources=tweak/Sources/Shared/LyricsTranslation
xcrun --sdk macosx clang -fobjc-arc -Wall -I"$sources" \
  harness/chatgpt-translation/check.m "$sources/SGChatGPTWire.m" \
  -framework Foundation -framework CoreFoundation -o "$build/wire-check"
"$build/wire-check"
domain="Vitrine.ChatGPTTest.$(uuidgen)"
"$build/wire-check" --write-prompt "$domain"
"$build/wire-check" --read-prompt "$domain"
xcrun --sdk macosx clang -fobjc-arc -Wall -I"$sources" \
  harness/chatgpt-translation/identity.m "$sources/SGChatGPTOAuth.m" "$sources/SGChatGPTWire.m" \
  -framework Foundation -framework CoreFoundation -framework Security -framework Network -o "$build/identity-check"
"$build/identity-check"
