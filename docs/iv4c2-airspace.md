# IV-4C.2 • Static US airspace and special use

Ground-test preview for the December 24, 2026 cycle. The PR changes the
generator and client. Build 8501 is unchanged. This is a supplemental
planning display with no current activation, TFR, SFRA or FRZ service.

## Data and limitations

The [source lock](iv4c2-lock.json) pins seven archives. Review all hashes,
counts, region limits and rule exceptions together at the next cycle change.
A checksum change, including a replacement of the mutable NOAA download,
requires a fresh review. The [FAA subscription](https://www.faa.gov/air_traffic/flight_info/aeronav/aero_data/NASR_Subscription/2026-12-24/)
provides class polygons, airway segments, fixes, navaids and special activity
XML. Neither the class shapes alone nor the presence of an airport is
sufficient to infer a complete airspace designation.

| Ground-test layer | Inventory | Interpretation |
| --- | ---: | --- |
| B/C/D | 1,287 | Unchanged IV-4C.1 source geometry |
| E2 / E3 / E4 | 511 / 69 / 272 | Surface areas and extensions |
| E5 / E6 / E7 | 3,342 / 66 / 78 | Transition, en route and offshore |
| General high E | 2 | Contiguous states with DC, and Alaska |
| Class A | 22 | Domestic and offshore previews, including two Gulf altitude bands |
| Geographic review items | 3 | Alaska Peninsula sector and two unresolved offshore areas |
| Class E airway references | 824 | Route and location combinations, 12,232 mapped segments |
| Published special use | 1,535 | Components of 1,240 named areas, including 233 subtraction components |

These 8,011 records overlap. A count of records is not a count of
independent airspaces. Search windows extend beyond US borders. A missing
record, a disabled layer or a schedule cannot establish clearance.

### Class A and general E

Use [14 CFR 71.33](https://www.law.cornell.edu/cfr/text/14/71.33),
[71.71](https://www.law.cornell.edu/cfr/text/14/71.71) and
[FAA JO 7400.11M](https://www.faa.gov/documentLibrary/media/Order/2026-07-30_Order_JO_7400.11M_Airspace_Designations_and_Reporting_Points_FINAL.pdf)
§§2000–2003 and 6000–6011. Map the domestic rules using generalized Census
boundaries and [NOAA territorial sea lines](https://www.nauticalcharts.noaa.gov/data/us-maritime-limits-and-boundaries.html).
Coastal joins, islands, inland waters and international borders are approximate.
Keep Class A's 18,000 ft MSL floor separate from its flight-level ceiling.
General high Class E has separate bands below 18,000 ft MSL and above FL600.
A cruise MSL value cannot establish pressure level or terrain clearance.

- Preserve western mainland Alaska. Flag the western Alaska Peninsula and
  Aleutian sector separately for review, including the distinct Control 1234H
  rule. The screening sector is not a legal definition of the peninsula.
  The Alaska Class A and general high E exceptions require terrain review.
- Apply the Hawaiian Islands High offshore polygon with the nearshore exclusion.
  Use the San Juan High radius independently. Split the Gulf at FL280 with
  a separate 26°N lower-band approximation. Use the NOAA coastal chain for
  Norton Sound and combine the Atlantic FIR sectors around San Juan.
- The offshore crosswalk uses §2003 horizontal descriptions and corresponding
  §6007 control outlines where applicable. Vertical limits come from §2003.
  These are planning approximations. Recheck FIR boundaries, radial changes,
  current amendments and overlapping designations before any acceptance.
- **Open discrepancy** — Control 1487H and Woody Island High both refer to
  59°08′34″N 147°16′06″W at a 149.5 NM arc around the Anchorage VOR/DME.
  The pinned TED coordinates (61.1678665, −149.96014422) put that point about
  146.12 NM from the station using a WGS84 geodesic. The importer checks this
  difference. Neither area is drawn as a verified Class A boundary. Corresponding
  E7 footprints prompt review only and can miss portions. Resolve the point,
  radius and applicable center with authoritative FAA clarification or an
  updated designation before treating this coverage as complete.

### Class E shapes and airways

Preserve the 4,338 published E records, including both multipolygons and
one exclusion. Repair the self-touching Maryland E5 ring (source ID 4025)
only if the result has one shell and one hole with the same area to within
1e-9 square degrees. Normalize floating point overflow at ±180°.
Topology-preserving simplification uses 0.000001° for E review and
0.00004° for its low-zoom display. The full-resolution source is the
independent route comparison input.

The V, T, G and R airway layer uses a nominal four-NM buffer on each side.
Avoid joining across the 144 published gaps between adjacent points and the
66 segments missing a resolvable border endpoint. Never substitute MEA for
a Class E floor. Width changes, protected turns, route-specific exceptions,
conditional exclusions, amendments and border segments require individual
review. The UI labels these corridors as references.

### Special use

| Published names | Total |
| --- | ---: |
| Military operations | 492 |
| Restricted | 489 |
| Warning | 195 |
| Alert | 36 |
| National security | 15 |
| Prohibited | 13 |

Preserve base, union and conditional exclusion components separately with
their altitude limits. Resolve R-4812's two linked horizontal projections.
The same source can contain exclusions at different heights. The display does
not subtract a footprint at every altitude. Inspect the published description
for governing limits and schedules. The importer handles signed arcs and
circles in nautical miles, statute miles and feet. It flags 29 components
with uncertain joins or topology, including six requiring geometry repair.
Check these against the published boundaries before accepting their accuracy.

MOAs alone do not establish a prohibition. The static catalog provides no
temporary MOA updates, current activation, uncharted controlled firing area
inventory or blanket assurance of completeness. See the [FAA AIM special-use
guidance](https://www.faa.gov/air_traffic/publications/aim_html/chap3_section_4.html).
Keep live notices and offline status work open for IV-4C.3.

## Verification

Run the Android workflow's generated-data preparation. For the independent
comparison, place the seven original ZIP archives under the filenames in
the lock in a local inputs directory.

```sh
/usr/bin/python3 scripts/verify_airspace_source.py inputs/air.zip
/usr/bin/python3 scripts/verify_extended_airspace.py inputs
/usr/bin/python3 -m unittest discover -s test -p 'test_*.py' -v
flutter test --no-pub --machine > results.jsonl
python3 scripts/check_test_run.py results.jsonl
flutter analyze --no-pub --no-fatal-infos
```

The verifier checks B/C/D/E source fields, E area tolerance, polygon validity
and the identity, class and subtraction status of every special-use component.
It uses the original B/C/D/E shapes and decoded derived layers for exhaustive
GEOS intersections. This tests the app's index and intersection algorithm.
It does not independently certify every arc, airway width or legal limit.
The expanded routes exercise a California MOA, Greensboro–Atlanta,
Seattle–Boston and the Alaska date line in both directions.

The pack is approximately 109 MiB compressed. Check Android packaging,
startup, peak memory, long route edits, map rendering and offline restart
on Samsung in IV-4F. Keep operational acceptance open.
