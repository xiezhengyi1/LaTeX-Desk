#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
dist="$root/dist"
case "${1:-}" in
    "") local_build=false ;;
    --local) local_build=true ;;
    *) echo 'Usage: scripts/build.sh [--local]' >&2; exit 64 ;;
esac
engine="${TECTONIC_BIN:-}"
if [[ -z "$engine" ]]; then
    engine="$(command -v tectonic || true)"
fi
# The bundled Codex command is a wrapper whose relative path would break after copying.
case "$engine" in
    */dependencies/bin/override/tectonic)
        engine="$(dirname "$engine")/../../native/tectonic/tectonic"
        ;;
esac
if [[ ! -x "$engine" ]] || ! /usr/bin/file "$engine" | /usr/bin/grep -q 'Mach-O'; then
    echo 'Set TECTONIC_BIN to the path of a native macOS Tectonic executable.' >&2
    exit 1
fi
if ! /usr/bin/lipo "$engine" -verify_arch "$(uname -m)"; then
    echo 'Tectonic must support the architecture of the build host.' >&2
    exit 1
fi

mkdir -p "$dist"
stage="$(mktemp -d "$dist/.build.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
app="$stage/LaTeX Desk.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/bin"
cp "$root/Info.plist" "$contents/"
if "$local_build"; then
    /usr/bin/plutil -insert LaTeXDeskUseTeXCache -bool YES "$contents/Info.plist"
else
    python3 "$root/scripts/tex-bundle.py" "$contents/Resources/texlive.zip"
fi
cp -R "$root/Resources/ReaderIcons" "$root/Resources/SVGEditor" "$root/Resources/Markdown" "$root/Resources/EditorToolbar" "$contents/Resources/"
cp "$root/ThirdParty/Tectonic-LICENSE" "$contents/Resources/"
cp "$engine" "$contents/Resources/bin/tectonic"

iconset="$stage/AppIcon.iconset"
mkdir -p "$iconset"
/usr/bin/sips --padToHeightWidth 248 248 --padColor 3F3F3F "$root/Resources/AppIcon.png" \
    --out "$stage/square-icon.png" >/dev/null
for size in 16 32 128 256 512; do
    /usr/bin/sips -z "$size" "$size" "$stage/square-icon.png" \
        --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina=$((size * 2))
    /usr/bin/sips -z "$retina" "$retina" "$stage/square-icon.png" \
        --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns "$iconset" -o "$contents/Resources/AppIcon.icns"
sync="$root/ThirdParty/SyncTeX"
cp "$sync/LICENSE" "$contents/Resources/SyncTeX-LICENSE"
for unit in synctex_parser synctex_parser_utils; do
    /usr/bin/clang -O2 -mmacosx-version-min=14.0 -c "$sync/$unit.c" -o "$stage/$unit.o"
done
sources=()
while IFS= read -r -d '' source; do
    sources+=("$source")
done < <(find "$root/Sources" -type f -name '*.swift' -print0)
/usr/bin/swiftc -import-objc-header "$sync/synctex_parser.h" "$stage/synctex_parser.o" "$stage/synctex_parser_utils.o" -lz -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
    "${sources[@]}" -o "$contents/MacOS/LaTeXDesk"

/usr/bin/codesign --force --sign - "$contents/Resources/bin/tectonic"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --deep --strict "$app"

destination="$dist/LaTeX Desk.app"
if [[ -e "$destination" ]]; then mv "$destination" "$stage/previous.app"; fi
if ! mv "$app" "$destination"; then
    if [[ -e "$stage/previous.app" ]]; then mv "$stage/previous.app" "$destination"; fi
    exit 1
fi
printf '%s\n' "$destination"
