#!/bin/bash
# Package the public build, never a copy from /Applications.
set -euo pipefail
cd "$(dirname "$0")/../.."

name='Tailnet 中文.app'
bundle="$PWD/build/macos/$name"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$bundle/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
out="$PWD/build/release"
mkdir -p "$out"
image="$out/Tailnet-CN-$version-macOS-arm64.dmg"
stage="$(mktemp -d "$PWD/build/macos/.image.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT

codesign --verify --deep --strict "$bundle"
ditto --norsrc --noextattr --noacl "$bundle" "$stage/$name"
cp packaging/macos/Install.txt "$stage/安装说明.txt"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -format UDZO -fs HFS+ -volname 'Tailnet 中文' \
    -srcfolder "$stage" "$image"
hdiutil verify "$image"
