#!/bin/zsh
# Runs the smoke test against a temporary copy of the live LaunchOS store (the original is only read).
set -euo pipefail
cd "${0:A:h}/.."
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
sqlite3 -readonly "$HOME/Library/Application Support/LaunchOS/LaunchOS.sqlite" "VACUUM INTO '$TMP/copy.sqlite'"
swiftc -o "$TMP/smoke" Sources/DB.swift Sources/Layout.swift Tests/main.swift -lsqlite3
"$TMP/smoke" "$TMP/copy.sqlite"
