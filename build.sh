#!/bin/sh
# Builds build/umo.app with the Command Line Tools only (no Xcode).
#   ./build.sh            build (universal: Apple silicon + Intel)
#   ./build.sh install    build, copy to /Applications, relaunch
#   ./build.sh dmg        build, then make build/umo-<version>.dmg and its .sha256
set -e
cd "$(dirname "$0")"
APP=build/umo.app
SIGN="${UMO_SIGN:-umo Local Signing}"   # a stable identity keeps macOS permissions across rebuilds
MIN=13.0                                 # keep in step with LSMinimumSystemVersion in Info.plist
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos$MIN" Sources/*.swift -o "build/obj/umo-$arch"
done
lipo -create build/obj/umo-arm64 build/obj/umo-x86_64 -output "$APP/Contents/MacOS/umo"
cp Info.plist "$APP/Contents/Info.plist"
cp umo.icns "$APP/Contents/Resources/umo.icns"
"$APP/Contents/MacOS/umo" --selftest

if security find-identity -p codesigning | grep -q "\"$SIGN\""; then
  codesign --force --options runtime --entitlements umo.entitlements --sign "$SIGN" "$APP"   # hardened runtime needs the entitlement for the microphone
else
  echo "No '$SIGN' identity: ad-hoc signing (permissions reset on every rebuild)"
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

case "$1" in
install)
  pkill -x umo 2>/dev/null || true
  rm -rf /Applications/umo.app
  cp -R "$APP" /Applications/umo.app
  open /Applications/umo.app || { sleep 2; open /Applications/umo.app; }   # right after quitting, the first try can be refused
  echo "Installed /Applications/umo.app"
  ;;
dmg)
  DMG="build/umo-$VERSION.dmg"
  STAGE=build/dmg
  rm -rf "$STAGE" "$DMG"
  mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"   # drag umo onto this to install
  hdiutil create -volname "umo $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
  rm -rf "$STAGE"
  (cd build && shasum -a 256 "umo-$VERSION.dmg" > "umo-$VERSION.dmg.sha256")
  echo "Made $DMG"
  cat "$DMG.sha256"
  ;;
esac
