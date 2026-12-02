#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
app="${1:-$root/dist/LaTeX Desk.app}"
plist="$app/Contents/Info.plist"
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$plist")
executable=$(/usr/bin/plutil -extract CFBundleExecutable raw -o - "$plist")
arch=$(/usr/bin/lipo -archs "$app/Contents/MacOS/$executable")
if [[ "$arch" == *" "* ]]; then arch=universal; fi
/usr/bin/codesign --verify --deep --strict "$app"

mkdir -p "$root/dist"
stage=$(mktemp -d "$root/dist/.dmg.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/volume"
/usr/bin/ditto --noextattr "$app" "$stage/volume/LaTeX Desk.app"
ln -s /Applications "$stage/volume/Applications"
name="LaTeX-Desk-$version-macOS-$arch.dmg"
/usr/bin/hdiutil create -quiet -fs HFS+ -format UDZO -volname "LaTeX Desk $version" \
    -srcfolder "$stage/volume" "$stage/$name"
/usr/bin/hdiutil verify -quiet "$stage/$name"
mv "$stage/$name" "$root/dist/$name"
printf '%s\n' "$root/dist/$name"
