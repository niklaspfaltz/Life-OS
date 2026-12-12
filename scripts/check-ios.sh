#!/usr/bin/env bash
# Checks the iOS sources on Linux (no Xcode available):
#   1. type-checks every StandardKit file that does not import an Apple-only framework,
#      against stand-ins for SwiftData and ActivityKit (scripts/ios-check/prepare.py);
#   2. syntax-checks (swiftc -parse) every Swift file under ios/ (app, widgets, intents, UI);
#   3. finds duplicate type names in a module and text that does not follow Dynamic Type
#      (scripts/check-dynamic-type.py, also a CI job).
# A clean run does NOT mean the app builds in Xcode; see docs/DEVELOPMENT_LOG.md.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${SWIFT_IMAGE:-swift:latest}"
WORK="$ROOT/ios/.typecheck"
rm -rf "$WORK"
python3 "$ROOT/scripts/ios-check/prepare.py" "$ROOT" "$WORK"
docker run --rm -v "$ROOT/ios:/ios" -w /ios/.typecheck "$IMAGE" bash -c '
  set -e
  echo "== type-check (Linux mirror) =="
  if ! swift build > build.log 2>&1; then
    sed "s/\x1b\[[0-9;]*m//g" build.log | grep -E "^/ios/.*(error|warning):" | sed "s#/ios/.typecheck/Sources/#mirror: #" | sort -u
    exit 1
  fi
  sed "s/\x1b\[[0-9;]*m//g" build.log | grep -E "^/ios/.*warning:" | sed "s#/ios/.typecheck/Sources/#mirror: #" | sort -u || true
  echo "type-check: OK"
  echo "== syntax check (swiftc -parse) =="
  files=$(find /ios -name "*.swift" -not -path "*/.typecheck/*" -not -path "*/.build/*" -not -path "*/StandardCore/*")
  count=$(echo "$files" | wc -l)
  swiftc -parse $files
  echo "syntax check: OK ($count files)"
'

# Two top-level types with one name in the same module only fail in Xcode (the Apple-only
# files are not type-checked here), so catch that by name.
echo "== duplicate type names =="
dupes=""
for module in "$ROOT"/ios/Packages/StandardKit/Sources/*/; do
  found=$(grep -rhoE "^(public |private |fileprivate |final )*(struct|enum|class|protocol|actor) [A-Za-z0-9_]+" --include=*.swift "$module" \
    | awk '{print $NF}' | sort | uniq -d)
  [ -n "$found" ] && dupes="$dupes $(basename "$module"): $found"
done
if [ -n "$dupes" ]; then echo "duplicate types:$dupes"; exit 1; fi
echo "duplicate types: none"

echo "== Dynamic Type =="
python3 "$ROOT/scripts/check-dynamic-type.py" "$ROOT"
