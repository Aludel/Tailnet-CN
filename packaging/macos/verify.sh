#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ "${GITHUB_ACTIONS:-}" == true && ! -e /Applications/Tailscale.app ]]
name='Tailnet 中文.app'
out="$PWD/build/release"
images=("$out"/*.dmg)
[[ ${#images[@]} == 1 && -f "${images[0]}" ]]
image="${images[0]}"
scratch="$(mktemp -d "$RUNNER_TEMP/tailnet.XXXXXXXX")"
disk="$scratch/disk"
mounted=false
pid=
cleanup() {
    if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi
    if $mounted; then hdiutil detach "$disk" -quiet || return; fi
    rm -rf "$scratch"
}
trap cleanup EXIT
mkdir -p "$disk" "$scratch/Applications"
hdiutil attach -readonly -noautoopen -nobrowse -mountpoint "$disk" -quiet "$image"
mounted=true
[[ "$(readlink "$disk/Applications")" == /Applications ]]
cmp packaging/macos/Install.txt "$disk/安装说明.txt"
app="$scratch/Applications/$name"
ditto "$disk/$name" "$app"
hdiutil detach -quiet "$disk"
mounted=false

cd "$app/Contents"
diff -u <(printf '%s\n' Info.plist MacOS/TailnetCN Resources/AppIcon.icns Resources/LICENSE.txt \
    Resources/zh-Hans.json _CodeSignature/CodeResources | LC_ALL=C sort) \
    <(find . ! -type d -print | sed 's|^\./||' | LC_ALL=C sort)
[[ -z "$(find . -type l -print)" ]]
[[ "$(lipo -archs MacOS/TailnetCN)" == arm64 ]]
cd - >/dev/null
cmp "$app/Contents/Resources/zh-Hans.json" shared/zh-Hans.json
cmp "$app/Contents/Resources/LICENSE.txt" LICENSE
cmp "$app/Contents/Info.plist" macos/Info.plist
cmp "$app/Contents/MacOS/TailnetCN" "build/macos/$name/Contents/MacOS/TailnetCN"
codesign --verify --deep --strict "$app"
echo 'DMG payload, arm64 architecture, ad hoc signature and glossary verified.'
"$app/Contents/MacOS/TailnetCN" &
pid=$!
xcrun swift packaging/macos/Smoke.swift "$pid"
wait "$pid"
pid=
cd "$out"
shasum -a 256 "$(basename "$image")" | tee SHA256SUMS-macos.txt
