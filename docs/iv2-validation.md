# IV-2 validation register

Baseline 011a49e. PR #39 adds independent reference cases. IV-2 stays open until each row has a recorded disposition and evidence for the release candidate. Keep the feature freeze through this review.

| Audit item | Work | Evidence required before closure |
| --- | --- | --- |
| 01 Invalid coordinates | A, PR #40 | Reject malformed catalog data and both invalid endpoints. Verify no partial fuel plan or numeric route total, and verify bad-pack messaging on device. |
| 02 Changing course with wind | B, PR #41 | Compare integrated time and fuel against independent long-leg references. Refuse infeasible sections. Verify the course model agrees with route depiction or disclose the difference. |
| 03 Aircraft and performance restore | C, single-record persistence | Interrupt saves in both orders and restart. Verify profile, explicit overrides and computed margins cannot silently mix revisions. |
| 04 NAVLOG field synchronization | C, revision-keyed input fields | Test real tab lifecycle, rapid profile selection, edits and applying defaults. Compare displayed inputs with computed totals. Record a negative reproduction if appropriate. |
| 05 Co-located fixes | D, zero movement | Test adjacent equal IDs, distinct IDs at identical coordinates, reorder and all-zero routes. Apply one explicit policy to calm and still-air totals. |
| 06 Unconfirmed defaults | C, explicit legacy review / blank first launch | Exercise first launch, migration, corrupt preferences and deliberate overrides. Identify example inputs or suppress unconfirmed estimates. |
| 07 Fuel roundoff | E, relative machine-noise comparison | Check decimal equality at 16.2 gallons and actual 0.001 gallon deficits without masking genuine shortfalls. |
| 08 Display precision | E, nonzero subdisplay labels | Exercise positive sub-minute, sub-tenth gallon and sub-tenth knot values using widget tests. Preserve unrounded totals. |
| 09 Singularities and numeric extremes | A and E, explicit technical envelope | Check date line, poles, near antipodes and input underflow. Still require an explicit operating range for implausibly large finite speeds and rates and tests of entry fields. |

## Final review

Re-run the full generated-data suite without skips on the exact candidate. Record the Android build, device and restart checks, independent numerical rerun, and outstanding risks. A passing pull request alone does not close IV-2.

## IV-2B reference method

On the sphere of radius 3440.065 NM, use PROJ geod_inverse for distance and geod_direct for the forward azimuth at each of 20,000 equal-length midpoints. For the local track unit vector t and wind velocity w pointing downwind, compute p = dot(t,w). Sum segment distance divided by p + sqrt(TAS² − |w|² + p²). The test fixtures use feasible synthetic examples. The app uses an independent adaptive integral. No forecast interpolation is assumed.

The three-leg regression now requires 47.988177617 gal including allowances and reserve. The previous initial-speed approximation required 48.188649309 gal. Retain the 48 gal case plus a separate 47.9 gal crossover fixture. Neither margin implies operational suitability.

Heading, correction and groundspeed describe departure. Straight map segments and corridor selection are unchanged. Check labels and frame times on Android before closing this item.

## IV-2C changes and test scope

The authoritative aircraft planning preference contains the active book, cruise values
and input provenance in one JSON record, written by one ordered queue. The route
store has no authority over aircraft performance. A legacy mismatch is preserved for
review but cannot feed ETE/fuel until confirmed or replaced by profile defaults.
Legacy custom values also require review, since old defaults and explicit inputs
were indistinguishable. Fresh installs have no assumed performance. Corrupt present
records fail closed without reading old keys or rewriting the book. Departure fuel
and wind basis remain session-only.

Native regression `test/iv2c_aircraft_planning_test.dart` covers both legacy split
directions, simulated write failure and restart, ordered rapid writes, explicit
override restoration, corrupt records, and retained/recreated input widgets.
The mock storage exercises record/queue semantics; physical Android process
termination and actual tab lifecycle remain device verification items.

## IV-2D/E closure candidate

Co-located positions, including equivalent dateline longitudes, contribute zero
time and fuel with no heading. A route containing only zero-distance legs has no
route ETE or cruise fuel. A missing or unsolvable moving leg still invalidates
the wind total. Displayed positive time under a minute, cruise fuel under a tenth
gallon and groundspeed under a tenth knot are labeled without implying zero.

Fuel comparisons normalize only an eight-epsilon relative noise band. Even at the
existing 1e9 US gal model cap the band is under 0.000002 gal; regression checks
preserve a genuine 0.001 gal deficit. Intermediate values are not display-rounded.

Technical numeric input envelope (not aircraft limits): 0.01–2000 KTAS,
0.01–10000 US gal/h and 0–500 kt manual wind. Reject nonfinite and underflowed
nonzero text; clearly label supported ranges at entry. Pre-existing profiles
outside the envelope must be rejected without overwriting stored data.

Native regression `test/iv2de_boundaries_test.dart` covers co-located and reordered
legs, all-zero totals, independent Decimal equality, real deficit/capacity warnings,
subdisplay widget formatting and parser/model boundaries. Device-level UI and
full packaged-candidate checks are still required.

## Independent recheck, PR #44 — IV-2 remains open

Baseline c5c1326. Flutter run 52745342528 reproduced the interrupted GPH
edit and missing zero endurance. Its three separate METAR reproductions
remain at 7b18da8 in the same branch history for issue #43. This change
does not modify the station service or its existing tests.

- **High, confirmed with simulated storage.** Start at 120 KTAS and 10 GPH.
  Type 1 then 12 and fail the second write. After restarting and entering
  10 gallons for 120 NM with 30 minutes reserve and no allowances, the old
  UI/store path used 1 GPH (+8.5 gal margin) instead of withholding a plan.
  The intended confirmed 12 GPH yields −8 gal. Version 2 stores unconfirmed
  edits as drafts, suppresses estimates and requires explicit confirmation
  of both values. Version 1 manual entries require review once. Defaults
  still apply immediately. Test failed confirmation, retry and restart.
- **Low, confirmed arithmetic and display.** At .3 gal departure, .1 taxi
  and .2 extra climb, the old subtraction omitted zero endurance. Test
  .299, .300 and .301 at 10 GPH for unavailable, zero and positive results.
  Check small positive distances and endurance remain distinct from zero.
- **Conditional trip carryover.** With manual wind selected and departure
  entered, clear or replace the route. Wind, note, timestamp and departure
  previously survived. Verify blank trip inputs and the visible still-air
  selection on a new trip. Confirmed aircraft settings continue across routes.
  Selecting another aircraft clears departure. Ordinary edits keep trip inputs.

Before sign-off, record the full Android run on this revision. On an upgraded
device check a v1 override, an interrupted edit, a confirmed edit and restart,
switching aircraft, NAVLOG and FUEL agreement, route clear and invalid-pack
messaging. The in-memory adapter cannot establish physical write durability.
