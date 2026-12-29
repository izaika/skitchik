#!/bin/bash
# ./build.sh               build and install into /Applications
# ./build.sh --no-install  only build into build/
# ./build.sh test          run the checks without showing any UI
set -euo pipefail
cd "$(dirname "$0")"
flags=(-swift-version 5 -target "$(uname -m)-apple-macos14.0")
mkdir -p build

if [[ "${1:-}" == "test" ]]; then
    sources=$(ls Sources/*.swift | grep -v '/main\.swift$')
    swiftc "${flags[@]}" $sources Tests/main.swift -o build/tests
    ./build/tests build
    exit
fi

app=build/Skitchik.app
rm -rf "$app" build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc "${flags[@]}" -O Sources/*.swift -o "$app/Contents/MacOS/Skitchik"
swift Tools/icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"

if [[ "${1:-}" == "--no-install" ]]; then
    echo "Built: $app"
    exit
fi

target=/Applications/Skitchik.app
# Replace only our own build, never another app that has the same name.
if [[ -e "$target" && "$(defaults read "$target/Contents/Info" CFBundleIdentifier 2>/dev/null)" != "local.skitchik" ]]; then
    echo "$target is taken by a different app" >&2
    exit 1
fi
rm -rf "$target"
cp -R "$app" "$target"
echo "Installed: $target"
