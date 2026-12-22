#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
sync=ThirdParty/SyncTeX
for unit in synctex_parser synctex_parser_utils; do
    clang -mmacosx-version-min=14.0 -c "$sync/$unit.c" -o "$stage/$unit.o"
done
sources=()
while IFS= read -r -d '' file; do sources+=("$file"); done < <(find Sources -name '*.swift' ! -name main.swift -print0)
swiftc -import-objc-header "$sync/synctex_parser.h" "$stage/"*.o -lz -swift-version 5 \
    -target "$(uname -m)-apple-macos14.0" "${sources[@]}" Tests/Editor/main.swift -o "$stage/editor-test"
"$stage/editor-test"
