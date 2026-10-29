#!/bin/zsh
# Build / test / run helper. Uses the full Xcode even if xcode-select points at the
# Command Line Tools. Usage: scripts/dev.sh [generate|build|test|run|install]
set -euo pipefail
cd "${0:A:h}/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED=build/DerivedData

generate() { xcodegen generate --quiet; }
build()    { generate; xcodebuild -project Notch.xcodeproj -scheme Notch -configuration Debug -derivedDataPath $DERIVED build | xcbeautify_or_cat; }
test()     { generate; xcodebuild -project Notch.xcodeproj -scheme Notch -derivedDataPath $DERIVED test | xcbeautify_or_cat; }
run()      { build; pkill -x Notch || true; open $DERIVED/Build/Products/Debug/Notch.app; }

# Release build into /Applications, then launch it (its first launch turns on launch at login).
# `run` also quits this copy; re-open /Applications/Notch.app afterwards.
install() {
  generate
  xcodebuild -project Notch.xcodeproj -scheme Notch -configuration Release -derivedDataPath $DERIVED build | xcbeautify_or_cat
  local app=$DERIVED/Build/Products/Release/Notch.app
  if codesign -dv "$app" 2>&1 | grep -q "Signature=adhoc"; then
    echo "warning: ad-hoc signed — permissions will be asked again after each install (see Config/Signing.local.xcconfig.example)"
  fi
  pkill -x Notch || true
  if [[ -d /Applications/Notch.app ]]; then
    [[ $(defaults read /Applications/Notch.app/Contents/Info CFBundleIdentifier) == com.brobertiello.notch ]] || { echo "error: /Applications/Notch.app is another app"; exit 1; }
    rm -rf /Applications/Notch.app
  fi
  ditto "$app" /Applications/Notch.app
  open /Applications/Notch.app
}

xcbeautify_or_cat() { if command -v xcbeautify >/dev/null; then xcbeautify; else grep -E "error|warning:|BUILD|TEST|Test (Suite|Case)|✔|✘|passed|failed" || true; fi; }

"${1:-build}"
