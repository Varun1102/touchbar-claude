#!/bin/sh
# Runs the transcript reader tests (tools/tests/main.swift).
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -o build/tests Sources/Details.swift tools/tests/main.swift -framework Cocoa
build/tests
