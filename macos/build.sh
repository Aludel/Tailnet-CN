#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
out="$PWD/build/macos"
app="$out/Tailnet 中文.app"
sources=(macos/{Language,Offline,Bridge,Profile,Model,Views,Toolbar,Taildrop,TransferViews,Launcher}.swift)
flags=(-swift-version 5 -parse-as-library)
mkdir -p "$out"

case "${1:-build}" in
  build)
    work="$(mktemp -d "$out/.bundle.XXXXXXXX")"
    trap 'rm -rf "$work"' EXIT
    bundle="$work/Tailnet 中文.app"
    contents="$bundle/Contents"
    mkdir -p "$contents/MacOS" "$contents/Resources"
    cp macos/Info.plist "$contents/"
    cp shared/zh-Hans.json "$contents/Resources/"
    cp LICENSE "$contents/Resources/LICENSE.txt"
    python3 tools/artwork.py macos "$work"
    iconutil -c icns -o "$contents/Resources/AppIcon.icns" "$work/AppIcon.iconset"
    xcrun swiftc "${flags[@]}" -target arm64-apple-macosx26.0 -Osize -whole-module-optimization "${sources[@]}" \
      -o "$contents/MacOS/TailnetCN"
    plutil -lint "$contents/Info.plist"
    codesign --force --sign - --identifier org.tailnetcn.panel "$bundle"
    codesign --verify --deep --strict "$bundle"
    if [[ -e "$app" || -L "$app" ]]; then
        echo "Move the previous build out of $out and try again." >&2
        exit 1
    fi
    mv "$bundle" "$app"
    printf 'Built %s\n' "$app"
    ;;
  gallery)
    cp shared/zh-Hans.json "$out/"
    xcrun swiftc "${flags[@]}" -target "$(uname -m)-apple-macosx26.0" -D GALLERY "${sources[@]}" tools/gallery/Gallery.swift -o "$out/Gallery"
    "$out/Gallery" "$PWD/build/demo/macos.json" "$PWD/build/gallery"
    ;;
  *)
    echo "Usage: bash macos/build.sh [build|gallery]" >&2
    exit 2
    ;;
esac
