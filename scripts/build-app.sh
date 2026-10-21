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
cp ThirdParty/FilesCommunity/Core/LICENSE "$application/Contents/Resources/Files-Community-LICENSE"
cp ThirdParty/FilesCommunity/Core/provenance.json "$application/Contents/Resources/Files-Core-provenance.json"
cp ThirdParty/FilesCommunity/Xaml/provenance.json "$application/Contents/Resources/Files-XAML-provenance.json"
cp ThirdParty/FilesCommunity/Xaml/Upstream/LICENSE-MIT "$application/Contents/Resources/Files-XAML-LICENSE"
cp "$binary_directory/MacExplorer" "$application/Contents/MacOS/MacExplorer.next"
mv -f "$application/Contents/MacOS/MacExplorer.next" "$application/Contents/MacOS/MacExplorer"
cp Resources/Info.plist "$application/Contents/Info.plist"
iconset="build/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Resources/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina_size=$((size * 2))
    sips -z "$retina_size" "$retina_size" Resources/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$application/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$application"
print -r -- "$PWD/$application"
