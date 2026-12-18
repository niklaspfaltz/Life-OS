#!/usr/bin/env bash
# Builds and tests StandardCore on Linux using the official Swift Docker image.
# Usage: scripts/test-core.sh [extra swift test args]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${SWIFT_IMAGE:-swift:latest}"
# The whole repository is mounted: some tests check files outside the package (the asset catalog).
docker run --rm -v "$ROOT:/repo" -w /repo/ios/Packages/StandardCore "$IMAGE" \
  bash -c "swift build --build-tests -Xswiftc -warnings-as-errors 2>&1 && swift test --skip-build $*"
