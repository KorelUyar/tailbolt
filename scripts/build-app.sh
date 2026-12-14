#!/bin/zsh
# Builds dist/Tailbolt.app (+ Share extension), ad-hoc signed, and dist/Tailbolt.zip.
# Usage: scripts/build-app.sh [--install]   (--install copies to /Applications and relaunches)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="2.3.5"
BUILD="$(date +%Y%m%d%H%M)"
# The macOS 27 SDK needs Xcode's SwiftUI macro plugin; the 26.5 SDK builds fine with the CLT alone.
SDK="${TAILBOLT_SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
[[ -d "$SDK" ]] || SDK="$(xcrun --show-sdk-path)"
export SDKROOT="$SDK"
# With Xcode selected (xcode-select), swift build takes Xcode's own newest SDK whatever SDKROOT says.
# The release is built with the Command Line Tools and the SDK named above, so say so.
[[ "$SDK" == /Library/Developer/CommandLineTools/* ]] && export DEVELOPER_DIR=/Library/Developer/CommandLineTools
# The classic build system, by name: once Xcode is on the Mac, SwiftPM defaults to the new one ("swiftbuild"),
# and that one stamps the binary as built with the SDK of the deployment target (14.0) instead of the real
# one. AppKit reads that stamp: the app would get the looks and the behaviour of a macOS 14 app.
SPM=(--build-system native)

# Universal binary: each architecture gets its own scratch path, lipo merges them.
ARCHS=(${=TAILBOLT_ARCHS:-arm64 x86_64})
typeset -A BINS
for arch in $ARCHS; do
  SCRATCH=".build/$arch"
  swift build $SPM -c release --scratch-path "$SCRATCH" --triple "$arch-apple-macosx14.0" --product Tailbolt
  swift build $SPM -c release --scratch-path "$SCRATCH" --triple "$arch-apple-macosx14.0" --product tailbolt-cli
  BINS[$arch]="$(swift build $SPM -c release --scratch-path "$SCRATCH" --triple "$arch-apple-macosx14.0" --show-bin-path)"
done
BIN="$(mktemp -d)"
for product in Tailbolt tailbolt-cli; do
  lipo -create $(for arch in $ARCHS; do echo "${BINS[$arch]}/$product"; done) -output "$BIN/$product"
done

APP=dist/Tailbolt.app
rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/PlugIns"
cp "$BIN/Tailbolt" "$APP/Contents/MacOS/Tailbolt"
cp "$BIN/tailbolt-cli" "$APP/Contents/Resources/tailbolt-cli"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"

# App icon: AppIcon.icns (light, every macOS) + Assets.car compiled from AppIcon.icon (macOS 26 light/dark
# look); see Resources/AppIcon/README.md. Menu-bar template glyphs are pre-rendered in Resources/
# (regenerate with: swift scripts/make-icon.swift --menubar Resources)
cp Resources/AppIcon/AppIcon.icns Resources/AppIcon/Assets.car "$APP/Contents/Resources/"
cp Resources/menubar*.png "$APP/Contents/Resources/"
# Localizations: English is the source language, German comes from de.lproj
cp -R Resources/en.lproj Resources/de.lproj "$APP/Contents/Resources/"
plutil -lint "$APP/Contents/Resources/de.lproj/Localizable.strings" >/dev/null

# Share extension (Finder → Teilen → Tailbolt)
APPEX="$APP/Contents/PlugIns/TailboltShare.appex"
mkdir -p "$APPEX/Contents/MacOS"
SHARE_SLICES=()
for arch in $ARCHS; do
  swiftc -O -sdk "$SDK" -target "$arch-apple-macos14.0" -parse-as-library -module-name TailboltShare \
    ShareExtension/ShareViewController.swift Sources/Tailbolt/ShareHandoff.swift -Xlinker -e -Xlinker _NSExtensionMain -framework AppKit \
    -o "$BIN/TailboltShare-$arch"
  SHARE_SLICES+=("$BIN/TailboltShare-$arch")
done
lipo -create $SHARE_SLICES -output "$APPEX/Contents/MacOS/TailboltShare"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" ShareExtension/Info.plist > "$APPEX/Contents/Info.plist"

codesign --force --sign - --entitlements ShareExtension/Share.entitlements "$APPEX"
codesign --force --sign - "$APP/Contents/Resources/tailbolt-cli"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
# The stamp must name the real SDK (see SPM above).
STAMP="$(otool -l "$APP/Contents/MacOS/Tailbolt" | awk '/LC_BUILD_VERSION/{f=1} f && $1=="sdk"{print $2; exit}')"
[[ "$STAMP" != 14.* ]] || { echo "error: the binary is stamped with SDK $STAMP, not the SDK it was built with" >&2; exit 1; }

ditto -c -k --keepParent "$APP" dist/Tailbolt.zip
echo "Built $APP ($BUILD)"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Tailbolt || true
  pkill -x Tailbeam || true          # pre-2.0 name; same port, so the old app must go
  sleep 0.5
  rm -rf /Applications/Tailbolt.app /Applications/Tailbeam.app "$HOME/Library/Services/Mit Tailbeam senden.workflow"
  cp -R "$APP" /Applications/Tailbolt.app
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Tailbolt.app
  pluginkit -a /Applications/Tailbolt.app/Contents/PlugIns/TailboltShare.appex || true
  /System/Library/CoreServices/pbs -update || true
  open /Applications/Tailbolt.app
  echo "Installed and launched /Applications/Tailbolt.app"
fi
