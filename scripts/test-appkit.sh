#!/bin/bash
set -euo pipefail

task_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$task_root"
swift build --build-system native --build-tests
task_bin=$(swift build --build-system native --show-bin-path)
task_developer=$(xcode-select -p)
task_frameworks="$task_developer/Platforms/MacOSX.platform/Developer/Library/Frameworks"
task_libraries="$task_developer/Platforms/MacOSX.platform/Developer/usr/lib"
task_objects="$task_bin/appkit-test-objects"

# Swift's command-line async runner can exit during AppKit sheet presentation.
# Link the existing test objects with a synchronous entry point that lets AppKit own it.
while IFS= read -r task_object; do
    case "$task_object" in
        */MacExplorerPackageTests.build/*) ;;
        *) printf '"%s"\n' "$task_object" ;;
    esac
done < "$task_bin/MacExplorerPackageTests.product/Objects.LinkFileList" > "$task_objects"

xcrun swiftc -g -parse-as-library -target "$(uname -m)-apple-macosx26.0" \
    "$task_root/scripts/AppKitTestMain.swift" "@$task_objects" \
    -F "$task_frameworks" -F "$task_developer/../SharedFrameworks" \
    -L "$task_libraries" -framework Testing -framework XCTest -lXCTestSwiftSupport -liconv \
    -Xlinker -rpath -Xlinker "$task_frameworks" \
    -Xlinker -rpath -Xlinker "$task_libraries" \
    -o "$task_bin/AppKitTests"
exec "$task_bin/AppKitTests" --testing-library swift-testing "$@"
