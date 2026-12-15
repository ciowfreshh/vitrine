#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cc -std=c11 -Wall -Wextra -Werror -Itweak/Sources harness/r15/policy.c -lm -o "$tmp/policy"
"$tmp/policy"
python3 harness/r15/check.py
