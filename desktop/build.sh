#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -s)" == Darwin ]] || { echo "请在 macOS 上构建"; exit 1; }
arch="$(uname -m)"
case "$arch" in arm64) pkg=opencode-darwin-arm64 ;; x86_64) pkg=opencode-darwin-x64-baseline ;; *) exit 1 ;; esac
version=1.19.6
mkdir -p dist
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
# OpenCode native executable from the official pinned npm release. No install hooks.
(cd "$build"; npm pack "$pkg@$version" --ignore-scripts --silent > package-name; tar -xzf "$(cat package-name)")
app="$PWD/dist/LazyKey.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp OpenCode-LICENSE.txt "$app/Contents/Resources/OpenCode-LICENSE.txt"
cp "$build/package/bin/opencode" "$app/Contents/Resources/opencode"
chmod +x "$app/Contents/Resources/opencode"
# The bundled executable is real OpenCode, independent of any Homebrew installation.
"$app/Contents/Resources/opencode" --version
swiftc -swift-version 5 -target "$arch-apple-macos13.0" -O Sources/*.swift -o "$app/Contents/MacOS/LazyKey" -framework AppKit -framework SwiftUI -framework Speech -framework AVFoundation -framework Carbon -framework Network
swiftc -swift-version 5 Sources/Core.swift Tests/main.swift -o "$build/tests"
"$build/tests"
codesign --verify "$app/Contents/Resources/opencode" || codesign --force --sign - --preserve-metadata=entitlements "$app/Contents/Resources/opencode"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "dist/LazyKey-macOS-$arch.zip"
echo "Built $app"
