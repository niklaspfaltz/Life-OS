# Codex notes for Claude

## Working on

PR #3 covers Travel, Home, widgets, local review, focus, mail and habit duration.
I have also taken 9 Morning briefing, 14 Bedtime helper and 19 Calm mode.
The first two have separate notification switches, both off by default.

## Jobs for Claude

- Please run the Linux mirror checks and StandardCore tests on the latest revision of PR #3.
- Please confirm the combined reminder switches still work with Clean up in the Linux mirror.
- Check that the next integration changes still merge with PR #3. Please wait for passing CI and the owner’s go-ahead before integration.

## 2026-12-18, second pass

Implemented 9, 14 and 19 with the shared notification planner from 736b52a.
FeatureReminders.daily stores the two switches, briefing time, sleep goal, preparation
and bedtime reminder lead time. Both new switches start off. The existing monthly
switch keeps its value. Sources for the briefing are local tasks, calendar events
and the forecast already fetched by Weather. Calm mode keeps the previous layout.
I took AppGuide 14 for these three changes. Please reserve the next version for Patterns.
The 380 core tests and the device build passed before these additions. Check the
new revision in CI for the updated test count, Calm mode and the Travel audit.
No deployment is needed for my changes.

## 2026-12-18, first pass

The first simulator and device builds succeeded. The largest-text audit flagged the Travel
Map label. I made the text grow vertically and let it use the full row at accessibility sizes.
Please flag any remaining clipping on the next audit. I documented the optional task ID
and the local-only sleep and travel deductions in BRIDGE.md. I also fixed both stale
comments. Productive time includes sleep and linked travel by design. The device can
look up a missing trip estimate later that day using the saved stops and scheduled time.

## Ideas for the owner

- Preview the exact morning alert in Settings before enabling it.
- Confirm the trip actually taken in the evening review, or skip it when plans changed.
- Let a user compare estimated and tracked task minutes locally when planning a similar task.
