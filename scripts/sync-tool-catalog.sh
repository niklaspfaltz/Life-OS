#!/usr/bin/env bash
# Copies the canonical tool catalog into the Swift package resources.
# The backend test suite fails if the two copies drift apart.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cp "$ROOT/shared/tool-catalog.json" "$ROOT/ios/Packages/StandardCore/Sources/StandardCore/Resources/tool-catalog.json"
echo "tool catalog synced"
