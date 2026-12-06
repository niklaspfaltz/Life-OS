# STANDARD — Development Log

## Session 1 — 2026-12-06

### Environment inspection
* Repository: empty (`README.md` only), branch `claude/adoring-hypatia-pocgvn`.
* Machine: Linux x86_64 (Ubuntu 24.04) cloud container. **No Xcode, no Apple SDKs,
  no simulator, no physical device.** No Mac attached via Remote Control.
* Swift: not installed natively; `swift:latest` Docker image (Swift 6.4.3,
  Linux) works → used to compile/test `StandardCore` and to syntax-check all
  Swift sources.
* Node 22.23 / npm 10 available → backend is built and tested here.

### Decisions
* XcodeGen (`ios/project.yml`) instead of a hand-written `.pbxproj`: reviewable,
  merge-friendly, generated on the Mac with one command.
* Two Swift packages: `StandardCore` (Linux-testable domain logic) and
  `StandardKit` (Apple frameworks).
* Deployment target iOS 18 (stable SwiftData + interactive widgets + Live Activities).
* Device = source of truth. Backend provides assistant proxy, MCP server and
  a controlled bridge (encrypted mirror of authorised modules + command queue)
  instead of a second independent database.
* Claude model `claude-opus-5-5` with adaptive thinking; manual tool loop
  because write tools need on-device approval.

(continued below as work progresses)
