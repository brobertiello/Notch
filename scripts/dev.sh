#!/bin/zsh
# Build / test / run helper. Uses the full Xcode even if xcode-select points at the
# Command Line Tools. Usage: scripts/dev.sh [generate|build|test|run]
set -euo pipefail
cd "${0:A:h}/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED=build/DerivedData

generate() { xcodegen generate --quiet; }
build()    { generate; xcodebuild -project Notch.xcodeproj -scheme Notch -configuration Debug -derivedDataPath $DERIVED build | xcbeautify_or_cat; }
test()     { generate; xcodebuild -project Notch.xcodeproj -scheme Notch -derivedDataPath $DERIVED test | xcbeautify_or_cat; }
run()      { build; pkill -x Notch || true; open $DERIVED/Build/Products/Debug/Notch.app; }

xcbeautify_or_cat() { if command -v xcbeautify >/dev/null; then xcbeautify; else grep -E "error|warning:|BUILD|TEST|Test (Suite|Case)|✔|✘|passed|failed" || true; fi; }

"${1:-build}"
