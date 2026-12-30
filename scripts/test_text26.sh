#!/bin/bash
# The fonts and text of iOS 26 that we give older systems, run on the Mac in place of its own.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd); work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; cd "$work"
sdk=$(xcrun --show-sdk-path); support=$sdk/System/iOSSupport
swift=(xcrun swiftc -sdk "$sdk" -O -wmo -parse-as-library -suppress-warnings -F "$support/System/Library/Frameworks" -I "$support/usr/include" -enable-experimental-feature ModuleSelector)
ours=("${swift[@]}" -target arm64-apple-ios16.0-macabi -enable-library-evolution -Xfrontend -disable-availability-checking -Xfrontend -disable-autolink-frameworks -emit-object)
"${ours[@]}" -module-name EncoreLineHeight -Xfrontend -module-abi-name -Xfrontend CoreText "$root/tweak/ios17/compat/LineHeight26.swift" -o line.o &
# Not optimized, so that a function of the module's own is still there to be called.
"${ours[@]}" -Onone -module-name EncoreGlass -Xfrontend -module-abi-name -Xfrontend SwiftUI "$root"/tweak/ios17/compat/{Glass17,Text26}.swift "$root/shims/missing/swiftui/Corners26.swift" -o text.o &
"${swift[@]}" -target arm64-apple-ios26.0-macabi -emit-object "$root/tests/mobile/Text26.swift" -module-name Client -o client.o &
for job in $(jobs -p); do wait "$job"; done
"${swift[@]}" -target arm64-apple-ios26.0-macabi client.o text.o line.o -framework SwiftUI -framework UIKit -framework CoreText -o client
nm -m client | grep -E '4FontV6scaled2by|4FontV.*7resolve2in' | grep -q '__text' || { echo 'the client does not use ours'; exit 1; }
./client
