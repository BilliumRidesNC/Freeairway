# Phase 1 ground-test checklist

Historical Phase 1 alpha ground-test procedure. The validation builds combined draft PRs #1–#4; the integration PR retains the tested app code and data without the temporary validation build workflow. Not a release or approval for actual flight planning.

## Install

- Review the CI logs: Python importer tests, Flutter route and data-status tests,
  analysis and debug APK build must all pass.
- Download the signed debug artifact from the Phase 1 validation workflow.
- Keep the old APK and any important route information backed up. Attempt an
  in-place update only if the package and signature match. If Android says the
  package conflicts, do not uninstall the existing app; report the message.
- Record device model, Android version and APK commit.

## Ground-based checks

1. Create a test route with a North Carolina airport, a South Carolina airport,
   and the same North Carolina airport again. Disable SC, force-close, and
   reopen. Check that all three waypoints and route markers survive in order.
2. Confirm NC, SC and VA show the 2026-11-26 effective cycle. The date-window
   indicator should become expired on December 24 UTC. Do not change system
   time merely to trigger it; automated tests cover that boundary.
3. Inspect an airport record, compare the longest published physical runway
   length and labeled CTAF/UNICOM with the source cycle's FAA files. These are
   planning data only, not runway declared distance or full communications.
4. Refresh weather while connected, then in airplane mode. Confirm failed
   observations are cached/stale or unavailable, never presented as live.
   Restore connectivity and refresh again.
5. Toggle demo weather. Confirm it is distinctly labeled and colored, never
   mistaken for actual observations. Exit demo mode.
6. Save a test route snapshot, change route order or a performance input, and
   confirm the change indicators work. Do not interpret still-air estimates
   as operational flight fuel planning.
7. Check narrow portrait, landscape and keyboard-open layouts; report clipped
   labels, unusable controls, and any freezes or crash.
8. Confirm the persistent navigation status and weather errors are visible and
   understandable. Verify all data against official sources for actual flight.
9. Verify the map controls have a visible gap below the search area, route-add
   notifications auto-dismiss, and Undo still works.

Report screenshots/steps and expected versus actual results. No public release
or merge to main until the owner reviews the results and authorizes the PRs.
