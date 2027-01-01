# IV-4C.2 • Static US airspace and special use

Ground-test preview for the December 24, 2026 cycle. The PR changes the
generator and client. Build 8501 is unchanged. This is a supplemental
planning display with no current activation, TFR, SFRA or FRZ service.

## Data and limitations

The [source lock](iv4c2-lock.json) pins seven archives and four FAA AIS chart layers. Review all hashes,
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
| Class A | 24 | Domestic and offshore previews, including two Gulf altitude bands |
| Review items | 10 | Alaska Peninsula, two offshore joins and seven airway cautions |
| Class E airway references | 824 | Route and location combinations, 2,801 corridor and 649 flare polygons |
| Published special use | 1,535 | Components of 1,240 named areas, including 233 subtraction components |

These 8,020 records overlap. A count of records is not a count of
independent airspaces. Search windows extend beyond US borders. A missing
record, a disabled layer or a schedule cannot establish clearance.

### Supplementary FAA sources

The FAA Aeronautical Information Services enroute layers are effective
December 24, 2026 through February 18, 2027. The pack retains the earlier
January 21 NASR cutoff. The four layers are
[Boundary Airspace](https://www.arcgis.com/home/item.html?id=67885972e4e940b2aa6d74024901c561),
[Special Use Airspace](https://www.arcgis.com/home/item.html?id=dd0d1b726e504137ab3c41b21835d05b),
[ATS Route](https://www.arcgis.com/home/item.html?id=acf64966af5f48a1a40fdbcb31238ba7)
and [Route Airspace](https://www.arcgis.com/home/item.html?id=8bf861bb9b414f4ea9f0ff2ca0f1a851).
The lock specifies exact queries, counts and SHA-256 digests. Each chart file
contains one GeoJSON feature per line with sorted keys and compact separators.
These are mutable services. A different page, count, identity or hash stops the
build. Never refresh the lock without reviewing geometry and cycle changes.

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
- **Control 1487H and Woody Island High.** Use the actual Class A offshore
  features 230 and 233, including their own 18,000 ft MSL to FL450 limits.
  No low-altitude boundary is used as the Class A outline for either area.
  WGS84 distances to vertices near the join agree with the 149.5 NM radius
  to within 0.02 NM using TED at 61.1678665, −149.96014422.
  JO 7400.11M §2003 gives 59°08′34″N 147°16′06″W, about 146.12 NM
  from TED. The two chart endpoints also differ slightly. Keep both source
  polygons intact and return review notices for the small sector containing
  the seam and the written point. The notice geometry never draws. An FAA
  correction or clarification is still needed for legal boundary acceptance.

### Class E shapes and airways

Preserve the 4,338 published E records, including both multipolygons and
one exclusion. Repair the self-touching Maryland E5 ring (source ID 4025)
only if the result has one shell and one hole with the same area to within
1e-9 square degrees. Normalize floating point overflow at ±180°.
Topology-preserving simplification uses 0.000001° for E review and
0.00004° for its low-zoom display. The full-resolution source is the
independent route comparison input.

The map uses the FAA corridor and flare polygons, including asymmetric
outlines. It no longer buffers every leg by four miles. Join Route Airspace
REF_ID by REF_CLASS to ATS Route RTPORT_ID (1) or ENRINFO_ID (2), limited
to low-level routes and the regulatory V, T, G and R inventory. Separate the
Alaska, Hawaiian and contiguous identifiers. Clip five northern or eastern
extensions to the existing search window. Search limits do not establish
international jurisdiction. Preserve 144 NASR gap flags without connecting
their endpoints. Never infer an airway floor from MEA.

- Five unlinked polygons have reviewed geometric matches, cited in
  [the importer](../scripts/faa_chart_geometry.py). These associations remain
  references. T369 and T797 are included. Quarantine V9 flare 5139 because
  its southern extent reaches 55.5°S. Retain its other chart shapes. Reject
  unexpected changes to these features. Only accept chart ring repairs with
  an area change below 1e-8 square degrees.
- [All 66 border records](iv4c2-border-review.csv) retain their NASR sequence
  and associated chart IDs. For 54, the named fix falls inside the airway
  polygon. This verifies the fix, not an exact border crossing. Ten have
  two border labels and no point coordinates. For V309 at WAZUR and V444 at
  OLARU in Alaska, the named fix lies outside the matched chart polygon.
  Do not invent endpoints or assume a route extends through another country.
  Check §§6010–6011, the chart and amendments before accepting exact extents.
- For 13 named segments and two border endpoints with a chart mismatch, the
  point and route checks include separate search windows on T227, T781,
  V102, V263, V309, V444 and V70. These use four NM for proximity only.
  They are never drawn or used for legal width or altitude determinations.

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
circles in nautical miles, statute miles and feet. The 29 previously flagged components are checked against FAA
chart features by identity, geometry and exclusion semantics. Preserve
AIXM vertical limits, schedules and notes. For 24 one-to-one footprints
the chart shape replaces the AIXM reconstruction. Require at least 98%
overlap in each direction as a mismatch guard, then verify the packed shape
against the chart vertices. At R-6312 the highway strip retains its 1,000 ft
AGL floor. For four A-381 components and one A-562A component the chart is
an aggregate. Keep the individual AIXM lines, anchor adjoining arcs to
explicit coordinates and verify containment within the chart envelope with
0.001° tolerance. No repaired AIXM ring from the six original topology
failures is used as a final footprint. These numerical checks are engineering
controls and do not establish legal accuracy.

MOAs alone do not establish a prohibition. The static catalog provides no
temporary MOA updates, current activation, uncharted controlled firing area
inventory or blanket assurance of completeness. See the [FAA AIM special-use
guidance](https://www.faa.gov/air_traffic/publications/aim_html/chap3_section_4.html).
Keep live notices and offline status work open for IV-4C.3.

## Verification

Run the Android workflow's generated-data preparation. For the independent
comparison, place the seven original ZIP archives and four canonical
chart files under the filenames in the lock in a local inputs directory.
Use the following from the repository root to populate the directory
for this edition. The script verifies every digest.

```sh
mkdir -p inputs
cd scripts
/usr/bin/python3 - <<'PYTHON'
import json, subprocess
from pathlib import Path
from extended_airspace import PIN, fetch_inputs
folder = Path('../inputs')
url = json.loads(PIN.read_text())['sources']['air']['url']
subprocess.run(['curl','-fLsS',url,'-o',str(folder/'air.zip')],check=True)
fetch_inputs(folder,folder/'air.zip')
PYTHON
cd ..
```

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
The nine bidirectional cases cover the California MOA,
Greensboro–Atlanta, Seattle–Boston, Alaska date line, both Alaska high areas,
the disputed join, A-632D, T797 and V309. Expected encounter counts in that
order are 4, 72, 240, 42, 4, 7, 6, 14 and 4. All 16 previous B/C/D fixtures
remain unchanged. The verifier checks the coverage of all 3,450 selected
chart features and rejects missing border rows and the quarantined flare.

Production and cached builds yielded the same 119,153,350-byte pack
(about 114 MiB, SHA-256 `bb274141c8363704f475228391ab60ca97ab84647f5190a2d8151b8ecd9f641b`). Check Android packaging,
startup, peak memory, long route edits, map rendering and offline restart
on Samsung in IV-4F. Keep operational acceptance open.
