#!/bin/sh
# Makes build/Looksee.dmg, signed with a Developer ID certificate. For the maintainer.
#
# To have Apple check it too, so it opens without a warning, save a login once:
#   xcrun notarytool store-credentials looksee
set -eu
cd "$(dirname "$0")/.."
app=build/Build/Products/Release/Looksee.app

# Apple's timestamp server sometimes doesn't answer, so try a few times.
sign() {
  for try in 1 2 3 4 5; do
    codesign --force --timestamp --sign "Developer ID Application" "$@" && return
    sleep 5
  done
  return 1
}

xcodebuild -project Looksee.xcodeproj -scheme Looksee -configuration Release -derivedDataPath build \
  clean build > build/release.log 2>&1 || { grep error: build/release.log; exit 1; }
sign --options runtime "$app"
codesign --verify --deep --strict "$app"

stage=$(mktemp -d)
ditto "$app" "$stage/Looksee.app"
ln -s /Applications "$stage/Applications"
rm -f build/Looksee.dmg
hdiutil create -quiet -volname Looksee -srcfolder "$stage" -format ULFO build/Looksee.dmg
rm -r "$stage"
sign build/Looksee.dmg

if xcrun notarytool history --keychain-profile looksee > /dev/null 2>&1; then
  xcrun notarytool submit build/Looksee.dmg --keychain-profile looksee --wait
  xcrun stapler staple build/Looksee.dmg
else
  echo "Not notarized: no login called \"looksee\" is saved."
fi
ls -lh build/Looksee.dmg
