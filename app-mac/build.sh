#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p bin
swiftc -O -swift-version 6 -target "$(uname -m)-apple-macosx14.0" \
  -module-cache-path "${TMPDIR:-/tmp}/freeskydive-swift-cache" \
  -parse-as-library \
  -framework AppKit -framework SwiftUI -framework Combine -framework Carbon \
  -framework ApplicationServices -framework AVFoundation -framework CoreGraphics -framework Foundation \
  Sources/*.swift -o bin/FreeSkydive
