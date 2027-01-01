# IV-4C.3B • Simulated TFR retrieval and timing

Ground tests only. This is a FreeAirway fixture format. It does not describe
an FAA endpoint, grant access or establish a latency or coverage guarantee.
The simulator takes an injected string source, clock, coverage scope, timeout
and maximum age. There is no live client, credential, app startup hook or
verified state. The fixture stays under test/ and outside the APK assets.

## Run and inspect

Run `flutter test test/iv4c3b_tfr_test.dart` from the Flutter project root.
The [synthetic example](../test/fixtures/iv4c3b-tfr.json) uses the KGSO–KATL
scenario label. It exercises two intervals across midnight UTC. The times,
shape and limits are invented. The ten-minute age limit and 50 ms timeout
are test inputs only.

- Each response carries a source timestamp, scope, completeness flag,
  event count and cumulative event journal. Sequence starts at one. Prior
  events must replay unchanged, including field order after JSON decoding.
  Amendments supply the full revised notice under its existing ID.
  Replacements supply a new ID and identify the retired ID. Cancellation
  explicitly targets an open ID. Events take effect when issued.
- Evaluate UTC windows as start inclusive and end exclusive. Keep gaps
  between recurrences distinct from expiry. Only a fixed final end proves
  scheduled expiration in this simulation. Estimated ends, event triggers
  and unknown schedules require review. Retain expired and retired records
  and all revisions. Use journal phaseAt for lifecycle decisions.
- Keep altitude references, conditions, exceptions and original text.
  The fixture supports circles in NM and one closed polygon ring in
  longitude/latitude order. Coordinate checks do not validate topology.
  Retain unsupported shapes for text review. Do not approximate them.
- Check status and source age independently of each notice. Only a complete
  simulated journal advances lastComplete. Partial rows and readable text
  are separate evidence, including potential new restrictions. A tentative
  cancellation cannot remove a known restriction. A newer complete journal
  must account for the observed event count. If history is inconsistent,
  investigate the fixture rather than resetting the journal automatically.
  Recreate the feed when changing scope.

## Remaining gates

[Supplemental use](supplemental-use.md) applies even to a complete empty
result. No route or map status changes in this phase. IV-4C.3C covers spatial
review, IV-4C.3D persistent warnings and offline recovery, IV-4C.3E the
device scenario and IV-4C.3F full regression. This journal is in memory only.

Before implementing live retrieval, check the actual FAA schema, source
identity, revision and cancellation semantics, recurrence rules, publication
lag, paging, coverage, missing geometry, replay and permitted use. Validate
with authorized examples. Do not assume the simulator's cumulative journal
or substitute simulation results for FAA evidence.
