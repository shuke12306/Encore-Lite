#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
out="$root/build/pair-out"
fixture="$root/diagnostics/ag-performance"
rev=83d7190e1152741409eb5e281f63abceb79ee239
if [[ "${ENCORE_CHAT_0612:-0}" == 1 ]]; then rev=0e5d4c72e355518f6ed4ed6cc52ce3edb7206c33; fi
if [[ "${ENCORE_CHAT_071:-0}" == 1 ]]; then rev=0eba9f62c9b2c1d74a50001b4d1ec549ecf8c39c; fi
file=shims/missing/swiftui/Scrolling.swift
if [[ "$1" == prepare ]]; then
    mkdir -p "$out"
    git init -q build/pair-src
    git -C build/pair-src fetch -q --depth=1 --no-tags https://github.com/px86-dev/Encore-Lite.git "$rev"
    git -C build/pair-src checkout -q --detach FETCH_HEAD
    # The storage test is also present upstream as of 0.7.1.
    filter='s/strong-encore-section/hosting-layout/'
    if [[ ! -f build/pair-src/scripts/test_storage_grid.sh ]]; then
        filter="$filter;"'/bash scripts\/test_storage_grid.sh/d'
    fi
    sed -e "$filter" \
        scripts/ci_ios16.sh > build/pair-src/scripts/ci_ios16.sh
fi
cd build/pair-src
test "$(git rev-parse HEAD)" = "$rev"
if [[ "$1" == prepare || "$1" == baseline ]]; then
    bash scripts/ci_ios16.sh "$1"
    exit
fi
if [[ "$1" == Candidate ]]; then
    git apply --check "$fixture/scroll.patch"
    git apply "$fixture/scroll.patch"
    test "$(git diff --name-only)" = "$file"
    python3 - "$file" "$fixture/DeliveryTest.swift" <<'PY'
from pathlib import Path
import sys
s = Path(sys.argv[1]).read_text()
pos = s[s.index('public struct ScrollPosition:'):s.index('@available(iOS 17.0, *)\npublic struct ScrollTarget {')]
delivery = s[s.index('@MainActor private final class SettledPosition'):s.index('@available(iOS 17.0, *)\nprivate struct EncorePositionModifier')]
checks = Path(sys.argv[2]).read_text()
Path('build/DeliveryTest.swift').write_text('import SwiftUI\nimport Foundation\n'+pos+delivery+checks)
PY
    xcrun swiftc -parse-as-library build/DeliveryTest.swift -o build/check-delivery
    build/check-delivery
    if [[ "${ENCORE_CHAT_071:-0}" == 1 ]]; then exit 0; fi
elif [[ "$1" == Diagnostic && "${ENCORE_CHAT_0612:-0}" == 1 ]]; then
    test -f shims/mobile/ChatMeter.m
else
    test "$1" == Upstream
    git diff --quiet
fi
git hash-object "$file" > "$out/$1.source"
bash scripts/ci_ios16.sh build
bash scripts/ci_ios16.sh test | tee "$out/$1.clients"
cp build/mobile/EncoreApps16.dylib "$out/$1.dylib"
LC_ALL=C sort build/ci-ios16/exports > "build/$1.exports"
if [[ "${ENCORE_CHAT_0612:-0}" == 1 ]]; then
    if [[ "$1" == Candidate ]]; then
        if grep -aFq 'encore-chat-v3-' "$out/Candidate.dylib"; then exit 1; fi
    elif [[ "$1" == Diagnostic ]]; then
        cmp build/Candidate.exports build/Diagnostic.exports
        grep -aFq 'encore-chat-v3-' "$out/Diagnostic.dylib"
        grep -aFq 'com.openai.chat' "$out/Diagnostic.dylib"
        if grep -E 'encoreCP(Count|Begin|End)|EncoreChatMeterV3' build/Diagnostic.exports; then exit 1; fi
        cd "$out"
        echo "$rev" > upstream.rev
        shasum -a 256 Candidate.dylib Diagnostic.dylib > SHA256SUMS
    fi
elif [[ "$1" == Candidate ]]; then
    cmp build/Upstream.exports build/Candidate.exports
    cd "$out"
    shasum -a 256 Upstream.dylib Candidate.dylib > SHA256SUMS
fi
