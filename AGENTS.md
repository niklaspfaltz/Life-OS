# Working on Life OS

Two coding agents build this repository for its owner: Claude (Claude Code) and Codex.
This file is their shared plan and the house rules. Read it before you start, and keep
the "Claimed work" table current so nothing is built twice.

## Who works where

- Integration branch: `claude/adoring-hypatia-pocgvn` (draft PR #1 into `main`).
- Codex works on its own branch cut from the latest integration branch
  (`codex/<topic>`), with a pull request into the integration branch. Claude's cloud
  session may push only to the integration branch, so Claude commits there directly
  and claims its work in the table first.
- Before you start, fetch, then look at the open pull requests, the `codex/*` and
  `claude/*` branches and the table below. If someone has claimed the work, build on
  their branch or choose something else.
- Claim work in the table in the first commit of your branch. Remove the row once
  the work is in the integration branch.

## Claimed work

| What | Who | Branch / PR | Since |
|---|---|---|---|
| Shared server: anyone with the app can create an account; server address built into the CI app (`OPEN_SIGN_UP`, `STANDARD_BACKEND_URL`) | Claude | `claude/adoring-hypatia-pocgvn` | 2026-12-18 |

## Checks before you push

- Backend: `cd backend && npx tsc --noEmit -p tsconfig.json && npx vitest run`.
- iOS on Linux: `scripts/check-ios.sh` (type check of a Linux mirror, syntax, duplicate
  types, Dynamic Type) and `scripts/test-core.sh` (StandardCore tests, needs Docker).
- SwiftUI and the app build only in CI (Xcode on macOS). The owner has no Mac and
  installs the CI artifact `LifeOS-ipa`.
- Since 2026-12-16 GitHub starts no CI job ("recent account payments have failed or
  your spending limit needs to be increased"). Until the owner fixes billing, say
  which checks ran locally and that the Xcode build is still open.

## House rules

- Keep `docs/DEVELOPMENT_LOG.md` and `docs/PROJECT_PLAN.md` current. Mark something ✅
  only when a test, the compiler or CI proved it; checks on a device stay 🟡.
- The app is called Life OS; its text is English, short and plain, and the design is
  minimal. Code names stay (STANDARD, the bundle id, the `standard://` scheme).
- No secrets, keys, server addresses or Vercel project ids in the repository. The app
  has no AI of its own and no Anthropic key: the user connects their own Claude
  through their Life OS server (MCP).
- Claude reads and writes only the modules the user allows. Health, Journal and Mail
  stay off until the user turns them on. Nothing is deleted without the user's
  confirmation, and every Claude action is in the audit log.
- No fake integrations or placeholder buttons. Hide what this install cannot use.
- Migrations in `backend/src/db.ts` run on the production database at the next start:
  only append new ones, never change or reorder existing ones. Deploy the backend
  after its tests pass and before an app that needs it.
