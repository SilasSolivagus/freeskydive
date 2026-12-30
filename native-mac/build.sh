#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p bin
swiftc -O -swift-version 6 -target "$(uname -m)-apple-macosx14.0" \
  -module-cache-path "${TMPDIR:-/tmp}/freeskydive-swift-cache" \
  -framework AppKit -framework CoreGraphics -framework ApplicationServices \
  -framework ImageIO -framework Foundation -framework ScreenCaptureKit \
  Sources/FreeSkydiveNative.swift -o bin/freeskydive-native
