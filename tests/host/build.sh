#!/bin/bash
# Compiles the test browser on a Mac: build.sh SOURCES OUT, with the assistant's sources and this folder side by side.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
nice -n 19 xcrun swiftc -swift-version 5 -parse-as-library -Onone -j 2 -o "$2" \
  -enable-upcoming-feature DisableOutwardActorInference -enable-upcoming-feature GlobalActorIsolatedTypesUsability \
  -enable-upcoming-feature InferIsolatedConformances -enable-upcoming-feature InferSendableFromCaptures \
  -enable-upcoming-feature NonisolatedNonsendingByDefault \
  "$1"/AssistantBrowser.swift "$1"/JSON.swift "$1"/Page/*.swift "$1"/DevTools/*.swift "$here/Host.swift"
