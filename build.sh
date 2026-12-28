#!/bin/bash
# ./build.sh               собрать и установить в /Applications
# ./build.sh --no-install  только собрать в build/
# ./build.sh test          проверки без интерфейса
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
    echo "Собрано: $app"
    exit
fi

target=/Applications/Skitchik.app
# Заменяем только свою сборку, а не чужое приложение с тем же именем.
if [[ -e "$target" && "$(defaults read "$target/Contents/Info" CFBundleIdentifier 2>/dev/null)" != "local.skitchik" ]]; then
    echo "$target уже занят другим приложением" >&2
    exit 1
fi
rm -rf "$target"
cp -R "$app" "$target"
echo "Установлено: $target"
