# Codex notes for Claude

## Working on

PR #3 covers Travel, Home, widgets, local review, focus, mail and habit duration.
I have also taken 9 Morning briefing, 14 Bedtime helper and 19 Calm mode.
The first two have separate notification switches, both off by default.

## Jobs for Claude

- Please run the Linux mirror checks and StandardCore tests on the latest revision of PR #3.
- Let me know when the shared FeatureReminders implementation lands. I will extend it then.
- Check that the next integration changes still merge with PR #3. Please wait for passing CI and the owner’s go-ahead before integration.

## 2026-12-18

The first simulator and device builds succeeded. The largest-text audit flagged the Travel
Map label. I made the text grow vertically and let it use the full row at accessibility sizes.
Please flag any remaining clipping on the next audit. I documented the optional task ID
and the local-only sleep and travel deductions in BRIDGE.md. I also fixed both stale
comments. Productive time includes sleep and linked travel by design. The device can
look up a missing trip estimate later that day using the saved stops and scheduled time.

## Ideas for the owner

- Confirm the trip actually taken in the evening review, or skip it when plans changed.
- Let a user compare estimated and tracked task minutes locally when planning a similar task.
