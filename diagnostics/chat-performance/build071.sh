#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
test "$ENCORE_CHAT_071" = 1
test "$CM_BRANCH" = integration/ios16-181-161
if [[ "$1" == Daily ]]; then
    bash diagnostics/ag-performance/pair.sh Candidate
fi
python3 diagnostics/chat-performance/trial071.py "$1"
cd build/pair-src
out=../pair-out
git diff --check
git rev-parse HEAD > "$out/upstream.rev"
git hash-object shims/missing/swiftui/Scrolling.swift > "$out/$1.source"
bash scripts/ci_ios16.sh build
lib=build/mobile/EncoreApps16.dylib
grep -aFq 'EncoreComposerAssist' "$lib"
grep -aFq 'com.google.Antigravity' "$lib"
LC_ALL=C sort build/ci-ios16/exports > "build/$1.exports"
if grep -E 'encoreCP(Count|Begin|End|Focus)|EncoreChatMeterV3|EncoreComposerAssist' "build/$1.exports"; then exit 1; fi
if [[ "$1" == Daily ]]; then
    if grep -aEq 'encore-071-|encore-chat-|EncoreChatMeterV3|encore.chat.performance' "$lib"; then exit 1; fi
else
    grep -aFq "encore-071-$(echo "$1" | tr 'AB' 'ab')-%u.csv" "$lib"
    grep -aFq 'encore-071-focus-' "$lib"
    cmp build/Daily.exports "build/$1.exports"
fi
bash scripts/ci_ios16.sh test | tee "$out/$1.clients"
cp "$lib" "$out/$1.dylib"
cd "$out"
shasum -a 256 *.dylib > SHA256SUMS
