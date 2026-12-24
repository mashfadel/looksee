#!/bin/sh
# Makes build/Looksee.dmg, signed with a Developer ID certificate. For the maintainer.
#
# To have Apple check it too, so it opens without a warning, save a login once:
#   xcrun notarytool store-credentials looksee
set -eu
cd "$(dirname "$0")/.."
app=build/Build/Products/Release/Looksee.app

xcodebuild -project Looksee.xcodeproj -scheme Looksee -configuration Release -derivedDataPath build \
  clean build > build/release.log 2>&1 || { grep error: build/release.log; exit 1; }
codesign --force --options runtime --timestamp --sign "Developer ID Application" "$app"
codesign --verify --deep --strict "$app"

stage=$(mktemp -d)
ditto "$app" "$stage/Looksee.app"
ln -s /Applications "$stage/Applications"
rm -f build/Looksee.dmg
hdiutil create -quiet -volname Looksee -srcfolder "$stage" -format ULFO build/Looksee.dmg
rm -r "$stage"
codesign --sign "Developer ID Application" --timestamp build/Looksee.dmg

if xcrun notarytool history --keychain-profile looksee > /dev/null 2>&1; then
  xcrun notarytool submit build/Looksee.dmg --keychain-profile looksee --wait
  xcrun stapler staple build/Looksee.dmg
else
  echo "Not notarized: no login called \"looksee\" is saved."
fi
ls -lh build/Looksee.dmg
