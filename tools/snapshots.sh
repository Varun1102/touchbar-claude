#!/bin/sh
# Renders every animation into build/snapshots.png (a contact sheet: one row per scene).
# Pass a word to render only matching scenes, e.g. ./tools/snapshots.sh wide
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -o build/snapshots Sources/Mascot*.swift tools/snapshots/main.swift -framework Cocoa
build/snapshots build/snapshots.png "$1"
echo "Wrote build/snapshots.png"
