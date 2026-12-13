#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
configuration="${1:-debug}"
swift build -c "$configuration"
binary_directory="$(swift build -c "$configuration" --show-bin-path)"
application="build/Mac Explorer.app"
mkdir -p "$application/Contents/MacOS" "$application/Contents/Resources"
# Earlier builds embedded the managed engine; preserve all other bundle artifacts.
rm -f "$application/Contents/Frameworks/Files.Core.dylib" "$application/Contents/Resources/FilesUI.json"
cp LICENSE-MIT LICENSE-MPL "$application/Contents/Resources/"
resource_bundle="MacExplorer_FilesApp.bundle"
ditto "$binary_directory/$resource_bundle" "$application/Contents/Resources/$resource_bundle"
cp "$binary_directory/MacExplorer" "$application/Contents/MacOS/MacExplorer.next"
mv -f "$application/Contents/MacOS/MacExplorer.next" "$application/Contents/MacOS/MacExplorer"
cp Resources/Info.plist "$application/Contents/Info.plist"
# macOS: Icon Composer document -> Assets.car with the light, dark, tinted and clear renditions, plus an AppIcon.icns fallback.
xcrun actool Resources/AppIcon.icon --compile "$application/Contents/Resources" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon AppIcon --output-partial-info-plist build/AppIcon.plist >/dev/null
codesign --force --sign - "$application"
print -r -- "$PWD/$application"
