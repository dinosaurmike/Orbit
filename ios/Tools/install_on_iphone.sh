#!/bin/zsh
# Builds Orbit, signs it with your team and installs it on your iPhone.
#   Tools/install_on_iphone.sh            lists your iPhones
#   Tools/install_on_iphone.sh <UDID>     builds, installs and opens it there
# The iPhone must be unlocked, connected (cable or same Wi-Fi) and in Developer Mode. The first time,
# Xcode registers the app's ID and this iPhone with your Apple developer team (-allowProvisioningUpdates).
set -e
cd "$(dirname "$0")/.."
if [[ -z "$1" ]]; then xcrun devicectl list devices | grep -E "Identifier|iPhone.*physical"; exit 0; fi
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
xcodebuild build -quiet -project Orbit.xcodeproj -scheme Orbit -configuration Release \
  -destination "id=$1" -derivedDataPath "$out" -allowProvisioningUpdates
app="$out/Build/Products/Release-iphoneos/Orbit.app"
xcrun devicectl device install app --device "$1" "$app"
xcrun devicectl device process launch --device "$1" "$(defaults read "$app/Info" CFBundleIdentifier)"
