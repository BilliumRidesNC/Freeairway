# Phase 2.8 — Regional data expansion (ground test)
The airport/navaid catalog and B/C/D airspace are derived from the same FAA NASR
cycle effective 2026-12-24. This is future-dated until the effective time.
The app conservatively displays the airport date transition on its effective day;
airspace has the exact 0901Z effective boundary. Verify current official data.
[FAA subscription](https://www.faa.gov/air_traffic/flight_info/aeronav/aero_data/NASR_Subscription/2026-12-24/).

The source archive URLs and exact audited SHA-256 values are maintained by
scripts/build_regional_data.py and [regional lock](phase28-regional-lock.json).
The five committed airport/navaid packs are regenerated and compared record-for-record
in validation (ignoring generatedAt). The expanded airspace asset is generated
from the pinned shape archive in validation builds, not committed as a binary.
The APK verifies all five packs, the manifest, generated airspace and all nine
existing aircraft registry shards byte-for-byte.

| Pack | Airport/landing facilities | Navaids |
|---|---:|---:|
| NC | 514 | 12 |
| SC | 209 | 11 |
| VA | 394 | 15 |
| DC | 15 | 1 |
| GA | 463 | 12 |

FAA state codes are retained, not geographically rewritten. VA enables DC
as a companion pack (both KIAD and KDCA), with DC also independently selectable.
No duplicate IDs. All 1,646 catalog point coordinates fall inside the declared
regional airspace envelope. This is not a guarantee of complete airspace.
Prior cycle CLT VOR identifier is absent from the new source-derived catalog;
KCLT airport remains. Existing routes referencing removed IDs must fail restore
explicitly rather than substituting coordinates.

The regional airspace envelope is [-86,30,-74,40] (west,south,east,north),
selecting 65 B, 60 C and 93 D records by intersection. Whole original polygon
rings are retained, including beyond the envelope, with no claim of coverage
outside it. Existing preview tests are retained and new control point checks
cover DC, VA, GA and SC. No Class E, special-use airspace, TFR, Washington SFRA/FRZ,
or active status determination is included. **Absence of boundaries does not
imply unrestricted airspace.** Official FAA sources govern. All testing is ground only.

Regional switches affect discovery, not geometry coverage or saved route
restoration. A viewport extending beyond coverage and taps outside the region
show explicit messages when the overlay is active. The Charlotte sectional
preview remains unchanged and is not statewide.

Device checks: enable VA, search KIAD and KDCA; confirm DC is included once.
Enable GA, search KATL and KSAV. Enable B/C/D, inspect Washington, Richmond,
Roanoke, Charlottesville, Charleston and Atlanta. Pan out past the rectangle
and verify the warning; zoom below 7 and back. Test offline, existing profiles
and saved routes, class filters, and toggling VA/DC independently. Compare
against official FAA current data before any real-world use.
