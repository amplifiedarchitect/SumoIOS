#!/bin/bash
# Compiles the check of the cloud models on a Mac: build.sh SOURCES OUT, with the assistant's sources in SOURCES.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
nice -n 19 xcrun swiftc -swift-version 5 -parse-as-library -Onone -j 2 -o "$2" \
  -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferSendableFromCaptures \
  "$1"/{AssistantBrowser,JSON,Words}.swift "$1"/Models/*.swift "$here/Main.swift"
