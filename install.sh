#!/bin/sh
# Builds Looksee and puts it in Applications. Run it again after every change.
#
#   ./install.sh                         build, install and open
#   INSTALL_TO=~/Applications ./install.sh   install somewhere else
set -eu
cd "$(dirname "$0")"
stop() { echo "$1" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || stop "Looksee needs a Mac with Apple silicon."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 27 ] || stop "Looksee needs macOS 27 or later. Update in System Settings > General > Software Update."
version=$(xcodebuild -version 2>/dev/null | sed -n 's/^Xcode \([0-9]*\).*/\1/p')
[ "${version:-0}" -ge 27 ] || stop "Building Looksee needs Xcode 27 or later. Get it from the App Store, open it once, then run this again.
If it is installed already: sudo xcode-select -s /Applications/Xcode.app"

# With an Apple Development certificate macOS remembers which folders you allowed between builds. Without one it asks again.
certificate=${SIGN_AS:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)}
folder=${INSTALL_TO:-/Applications}

echo "Building Looksee. The first time takes a minute or two."
mkdir -p build
xcodebuild -project Looksee.xcodeproj -scheme Looksee -configuration Release -derivedDataPath build \
  build > build/install.log 2>&1 || {
  grep -E 'error:' build/install.log | sort -u | head -20 >&2
  stop "The build failed. The full log is in build/install.log."
}

app=build/Build/Products/Release/Looksee.app
[ -z "$certificate" ] || codesign --force --options runtime --sign "$certificate" "$app" 2>> build/install.log ||
  echo "Could not sign with $certificate, so macOS will ask for your folders again after each build."

pkill -x Looksee 2>/dev/null && sleep 1 || true
mkdir -p "$folder"
rm -rf "$folder/Looksee.app"
ditto "$app" "$folder/Looksee.app"
open "$folder/Looksee.app"
echo "Looksee is in $folder and open in your menu bar. Press Option-Shift-Space to search."
