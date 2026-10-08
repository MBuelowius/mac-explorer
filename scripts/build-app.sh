#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
configuration="${1:-debug}"
swift build -c "$configuration"
binary_directory="$(swift build -c "$configuration" --show-bin-path)"
application="build/Mac Explorer.app"
mkdir -p "$application/Contents/MacOS" "$application/Contents/Resources"
cp "$binary_directory/MacExplorer" "$application/Contents/MacOS/MacExplorer.next"
mv -f "$application/Contents/MacOS/MacExplorer.next" "$application/Contents/MacOS/MacExplorer"
cp Resources/Info.plist "$application/Contents/Info.plist"
codesign --force --sign - "$application"
print -r -- "$PWD/$application"
