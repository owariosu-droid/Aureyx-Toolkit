#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
sdk=$(xcrun --sdk macosx --show-sdk-path)
root="$HOME/Applications"
mkdir -p "$root"
if [[ ${1:-} == --stage ]]; then
 tmp=$2
else
 tmp=$(mktemp -d "$root/.quickdrop.XXXXXXXX")
fi
app="$tmp/Aureyx Toolkit.app"
c="$app/Contents"
mkdir -p "$c/MacOS" "$c/Resources"
step(){ echo "$1"; printf '%s\n' "$1" > "$tmp/step"; }
step "Compiling Apple Silicon and Intel builds"
compile(){
 local arch=$1
 exec xcrun --sdk macosx swiftc -j 2 -sdk "$sdk" -target "${arch}-apple-macosx13.0" -swift-version 5 -parse-as-library Studio.swift Wallpaper.swift Toolkit.swift Sources.swift Updates.swift Trust.swift -o "$tmp/$arch"
}
compile arm64 &
arm=$!
compile x86_64 &
intel=$!
trap 'kill "$arm" "$intel" 2>/dev/null || true; exit 130' INT TERM
result=0
wait "$arm" || result=1
if [[ "$result" == 0 ]]; then step "Apple Silicon ready. Checking Intel build"; fi
wait "$intel" || result=1
trap - INT TERM
if [[ "$result" != 0 ]]; then echo "Compiler failed. Check the errors above."; exit 1; fi
step "Combining both architectures"
bin="$c/MacOS/AureyxToolkit"
xcrun lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$bin"
chmod 755 "$bin"
cp Info.plist "$c/"
cp Drop.icns "$c/Resources/AureyxBlack.icns"
cp engine.sh media.sh transfer.js pin.js Swap.sh "$c/Resources/"
if [[ -f Background ]]; then cp Background "$c/Resources/Background"; fi
step "Signing and verifying Aureyx Toolkit"
plutil -lint "$c/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict --all-architectures --verbose=2 "$app"
xcrun lipo "$bin" -verify_arch arm64 x86_64
step "Verified. Preparing restart"
cp Swap.sh "$tmp/Finish Update.command"
chmod 700 "$tmp/Finish Update.command"
if [[ ${1:-} != --stage ]]; then
 /bin/bash Swap.sh "$tmp" 0 "$root/Aureyx Toolkit.app"
fi
