#!/usr/bin/env bash
# Builds and tests StandardCore on Linux using the official Swift Docker image.
# Usage: scripts/test-core.sh [extra swift test args]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${SWIFT_IMAGE:-swift:latest}"
docker run --rm -v "$ROOT/ios/Packages/StandardCore:/pkg" -w /pkg "$IMAGE" \
  bash -c "swift build --build-tests -Xswiftc -warnings-as-errors 2>&1 && swift test --skip-build $*"
