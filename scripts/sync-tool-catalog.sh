#!/usr/bin/env bash
# Copies the canonical tool catalog and the shared test fixtures into the Swift package.
# The backend test suite fails if the copies drift apart.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cp "$ROOT/shared/tool-catalog.json" "$ROOT/ios/Packages/StandardCore/Sources/StandardCore/Resources/tool-catalog.json"
cp "$ROOT/shared/fixtures/read-parity.json" "$ROOT/ios/Packages/StandardCore/Tests/StandardCoreTests/Fixtures/read-parity.json"
echo "tool catalog and fixtures synced"
