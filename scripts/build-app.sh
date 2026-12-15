#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
configuration="${1:-debug}"
swift build -c "$configuration"
binary_directory="$(swift build -c "$configuration" --show-bin-path)"
application="build/Refiles.app"
mkdir -p "$application/Contents/MacOS" "$application/Contents/Resources"
# Earlier builds embedded the managed engine; preserve all other bundle artifacts.
rm -f "$application/Contents/Frameworks/Files.Core.dylib" "$application/Contents/Resources/FilesUI.json"
cp LICENSE-MIT LICENSE-MPL "$application/Contents/Resources/"
resource_bundle="Refiles_FilesApp.bundle"
ditto "$binary_directory/$resource_bundle" "$application/Contents/Resources/$resource_bundle"
cp "$binary_directory/Refiles" "$application/Contents/MacOS/Refiles.next"
mv -f "$application/Contents/MacOS/Refiles.next" "$application/Contents/MacOS/Refiles"
cp Resources/Info.plist "$application/Contents/Info.plist"
# Upstream injects its GitHub OAuth app's client ID in CI; without one, GitHub sign-in reports that GitHub is unreachable.
if [[ -n "${GITHUB_CLIENT_ID:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Add :GitHubClientId string $GITHUB_CLIENT_ID" "$application/Contents/Info.plist"
fi
# macOS: Icon Composer document -> Assets.car with the light, dark, tinted and clear renditions, plus an AppIcon.icns fallback.
xcrun actool Resources/AppIcon.icon --compile "$application/Contents/Resources" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon AppIcon --output-partial-info-plist build/AppIcon.plist >/dev/null
# A certificate keeps the designated requirement stable across builds, so Full Disk Access survives updates;
# an ad-hoc signature changes with every build and macOS forgets the grant.
identity=-
security find-identity -v -p codesigning | grep -q '"Apple Development' && identity="Apple Development"
widget_sources=src/Files.LiveActivityWidget
widget="$application/Contents/PlugIns/RefilesLiveActivity.appex"
mkdir -p "$widget/Contents/MacOS"
cp "$widget_sources/Info.plist" "$widget/Contents/Info.plist"
for key in CFBundleVersion CFBundleShortVersionString; do
    plutil -replace "$key" -string "$(plutil -extract "$key" raw "$application/Contents/Info.plist")" "$widget/Contents/Info.plist"
done
# Compile the attributes with the same module name in the app and widget.
xcrun --sdk macosx swiftc -swift-version 6 -parse-as-library -application-extension \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target "$(uname -m)-apple-macos27.3" \
    -module-name FilesLiveActivity src/Files.LiveActivity/FileOperationActivity.swift \
    "$widget_sources/FileOperationWidget.swift" -o "$widget/Contents/MacOS/RefilesLiveActivity"
codesign --force --sign "$identity" --entitlements "$widget_sources/Widget.entitlements" "$widget"
codesign --force --sign "$identity" "$application"
print -r -- "$PWD/$application"
