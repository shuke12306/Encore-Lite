#!/bin/bash
# Both hosted Mac workflows use the same iOS 16 library inputs and verification.
set -euo pipefail
cd "$(dirname "$0")/.."
tools="$PWD/build/ci-ios16"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 PYTHONUNBUFFERED=1

if [[ "${1:-}" == prepare ]]; then
    test "$(uname -m)" = arm64
    sw_vers
    xcodebuild -version
    xcrun swiftc --version
    xcrun --sdk macosx --show-sdk-version
    df -h .
    python3 --version
    python3 -m venv "$tools"
    "$tools/bin/python3" -m pip install --only-binary=:all: 'numpy>=2,<3'
    if [[ ! -s "$(brew --prefix opus)/lib/libopus.a" ]]; then
        brew install opus
    fi
fi

source "$tools/bin/activate"
ENCORE_OPUS_PREFIX="$(brew --prefix opus)"
export ENCORE_OPUS_PREFIX
test -s "$ENCORE_OPUS_PREFIX/lib/libopus.a"

case "${1:-}" in
    prepare)
        python3 scripts/build_mobile.py --check-inputs
        ;;
    baseline)
        bash scripts/ios15_baseline.sh 20H19
        ;;
    build)
        python3 scripts/build_lite.py --prepared
        cd build/mobile
        lipo EncoreApps16.dylib -verify_arch arm64
        xcrun vtool -show-build EncoreApps16.dylib
        codesign --verify --strict --verbose=2 EncoreApps16.dylib
        nm -gjU EncoreApps16.dylib > "$tools/exports"
        grep -F '_$s7SwiftUI7SectionV6create10isExpanded' "$tools/exports"
        grep -F '_$s7EncoreX7SectionV6create10isExpanded' "$tools/exports"
        grep -i 'listsectionspacing' ../../shims/mobile/forced.txt > "$tools/spacing"
        test "$(wc -l < "$tools/spacing")" -eq 7
        while read -r symbol; do
            grep -Fx "$symbol" "$tools/exports"
        done < "$tools/spacing"
        shasum -a 256 EncoreApps16.dylib | tee SHA256SUMS
        ;;
    test)
        # Run the storage policy on the host as well as checking iOS linkage.
        xcrun swiftc -parse-as-library -target arm64-apple-macosx13.0 -DENCORE_MOBILE \
            shims/extensions/CoalescedUpdates.swift shims/extensions/StorageGrid.swift \
            tests/mobile/StorageGridTests.swift tests/mobile/StorageGridRendering.swift \
            -o "$tools/storage-grid-tests"
        "$tools/storage-grid-tests"
        # Report both PRs even when one of the checks fails.
        failed=()
        for client in older-section section encore-section strong-encore-section list-spacing animated-body; do
            echo "Checking $client"
            python3 scripts/test_swift_clients.py --sdk build/sdk131/ios16_tbds \
                --client "$client" || failed+=("$client")
        done
        if (( ${#failed[@]} )); then
            echo "Failed SwiftUI clients: ${failed[*]}" >&2
            exit 1
        fi
        ;;
    *)
        echo "Usage: bash $0 {prepare|baseline|build|test}" >&2
        exit 2
        ;;
esac
