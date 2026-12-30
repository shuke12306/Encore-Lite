#!/bin/bash
# Build two standalone development fixtures. Neither embeds a compatibility library.
set -euo pipefail
cd "$(dirname "$0")/../.."
out="$PWD/build/menu-probe"
src="$PWD/diagnostics/menu-picker/MenuProbe.swift"
mkdir -p "$out"
xcodebuild -version
xcrun swiftc --version
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
xcrun --sdk macosx swiftc -O -parse-as-library -D CHECK_COPIES "$src" -o "$out/copies"
"$out/copies"

for os in 16 26; do
    name="MenuProbe$os"
    dir="$(mktemp -d "$out/work.$os.XXXXXXXX")"
    app="$dir/Payload/$name.app"
    mkdir -p "$app"
    xcrun --sdk iphoneos swiftc -sdk "$sdk" -target "arm64-apple-ios$os.0" \
        -parse-as-library -O -whole-module-optimization -module-name "$name" \
        -g -emit-executable "$src" -o "$app/$name"
    python3 - "$app/Info.plist" "$name" "$os" <<'PY'
import plistlib
import sys
path, name, target = sys.argv[1:]
with open(path, 'wb') as f:
    plistlib.dump(dict(CFBundleDevelopmentRegion='en', CFBundleExecutable=name,
                       CFBundleName=name, CFBundleDisplayName='Menu ' + target,
                       CFBundleIdentifier='dev.encoretests.menuprobe' + target,
                       CFBundleInfoDictionaryVersion='6.0', CFBundlePackageType='APPL',
                       CFBundleShortVersionString='1.0', CFBundleVersion='1',
                       MinimumOSVersion=target + '.0', CFBundleSupportedPlatforms=['iPhoneOS'],
                       UIDeviceFamily=[1, 2], LSRequiresIPhoneOS=True, UILaunchScreen={}), f)
PY
    plutil -lint "$app/Info.plist"
    xcrun lipo "$app/$name" -verify_arch arm64
    xcrun vtool -show-build "$app/$name" | tee "$out/$name.build.txt"
    grep -Eq "minos +$os[.]0" "$out/$name.build.txt"
    xcrun dsymutil "$app/$name" -o "$dir/$name.app.dSYM"
    xcrun dwarfdump --uuid "$app/$name" "$dir/$name.app.dSYM"
    xcrun nm -ju "$app/$name" | grep -E 'SwiftUI.*(PickerV|MenuV|ForEachV|SectionV|TagTrait|TagValueTrait)' \
        | sort -u | tee "$out/$name.imports.txt"
    for family in PickerV MenuV ForEachV SectionV; do
        grep -q "$family" "$out/$name.imports.txt"
    done
    codesign --force --sign - --timestamp=none "$app"
    codesign --verify --strict "$app"
    (cd "$dir" && /usr/bin/zip -q -r "$name.ipa" Payload && \
        /usr/bin/zip -q -r "$name.dSYM.zip" "$name.app.dSYM")
    cp "$dir/$name.ipa" "$dir/$name.dSYM.zip" "$out/"
    unzip -tq "$out/$name.ipa"
done
(cd "$out" && shasum -a 256 MenuProbe{16,26}.ipa > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
