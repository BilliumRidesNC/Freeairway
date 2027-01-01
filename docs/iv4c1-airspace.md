# IV-4C.1 • Nationwide US Class B, C and D

Engineering validation on December 31, 2026. Ground and simulator use only.
Build 8501 remains the regional baseline. This change takes effect when the
Android workflow next generates and packages its assets.

## Source and scope

Use the [FAA December 24 subscription](https://www.faa.gov/air_traffic/flight_info/aeronav/aero_data/NASR_Subscription/2026-12-24/)
and its [Class Airspace archive](https://nfdc.faa.gov/webContent/28DaySub/2026-12-24/class_airspace_shape_files.zip).
The source SHA-256, regional control counts and national inventory are pinned
in [the cycle lock](phase211-regional-lock.json). The airspace window runs
from December 24 at 09:01 UTC until January 21, 2027 at 09:01 UTC, exclusive.
The earlier waypoint cutoff still applies to the bundle.

| FAA records | Regional baseline | Nationwide |
| --- | ---: | ---: |
| B | 65 | 369 |
| C | 80 | 340 |
| D | 106 | 578 |
| Total | 251 | 1,287 |

All source B/C/D records are included, including five exclusion records and
territorial shapes in the file. Counts measure records, which can include
multiple sectors or shelves at one airport. The importer retains the full
geometry across state and coastal boundaries and preserves source fields.
The old regional envelope is only an import cross-check.

The search windows cover the contiguous states, Alaska on both sides of
180°, Hawaii, Puerto Rico and the US Virgin Islands, Guam and Saipan. They
are broad search limits, not jurisdiction boundaries. Only US records are
reviewed, even where a leg crosses foreign territory. A match is horizontal
and does not resolve operating hours or establish clearance. An empty result
cannot rule out restrictions. Classes A and E, special-use airspace, SFRA/FRZ
and TFRs remain outside this change. Sectional coverage remains regional.
The [supplemental use requirements](supplemental-use.md) still apply.

## Data and route checks

- The generated gzip is 58,511,115 bytes in the validation environment.
  Schema 2 stores one record per line with little-endian Float64 longitude
  and latitude pairs encoded in base64. Generation and loading reject
  unexpected counts, unsupported geometry and a compressed size above
  72 MiB. Update the lock, decoder, package gate and controls together on
  a source cycle change. Production loading rejects the regional schema.
- A separate GDAL comparison matched all 4,151,323 coordinate pairs including
  closures, ring order, retained source fields and exclusion flags. The
  package check also rejected regional, incomplete and truncated fixtures.
- Search windows included all 18,954 facility and 773 navaid points. Focused
  horizontal matches covered all 50 states and DC. These checks measure
  search reach and selected polygon membership separately.
- Compare the [16 route cases](../test/fixtures/iv4c1-routes.json) with
  exhaustive GEOS intersections against the original shapes in EPSG:3857.
  Both directions returned identical record sets in Flutter. Cases include
  Greensboro–Atlanta, Seattle–Boston, Anchorage, Honolulu, Bethel, a second
  Aleutian date-line crossing with no hits, coastal Florida and New York–New
  Jersey. Additional tests cover contacts, holes, disjoint parts, partial
  review, unsupported geometry, class filters and out-of-area legs.
- Map and route review split crossing legs at the date line. The geometry
  represents straight Web Mercator segments. The display uses simplified
  outlines below zoom 12. Full geometry drives point and route checks at
  every zoom, regardless of the display simplification. Route checks include
  classes hidden on the map.
- A one-degree index limits map work and route transfers. Projections are
  reused across legs in one review. The North Carolina sample selected 55,057
  full-detail vertices. Greensboro–Atlanta shortlisted 21 records and hit
  18. Seattle–Boston shortlisted 21 and hit 19. The Linux Flutter test run
  took about two seconds to decode and index the pack. Recheck cold start,
  peak memory, dense Atlanta pans, long routes and offline restart on Samsung
  during IV-4F. Host measurements cannot establish phone performance.

## Reproduction

Follow the generated-asset preparation in the Android workflow. Keep the
original FAA ZIP available for the independent comparison. Run from the
repository root with GDAL installed for system Python.

```sh
/usr/bin/python3 scripts/build_regional_data.py --output regional-validation --lock docs/phase211-regional-lock.json
cp regional-validation/airspace_preview.json.gz assets/data/airspace_preview.json.gz
/usr/bin/python3 scripts/verify_airspace_source.py class_airspace_shape_files.zip
/usr/bin/python3 -m unittest discover -s test -p 'test_*.py' -v
flutter pub get
flutter test --no-pub --machine > results.jsonl
python3 scripts/check_test_run.py results.jsonl
flutter analyze --no-pub --no-fatal-infos
```

The complete generated-data run used Flutter 3.50.4 with all 51 waypoint
packs, the registry, 781 core chart tiles and the chart download fixtures.
All 15 optional downloads passed preparation checks. The packaging verifier
also passed against a local archive of the generated assets. Android build,
signature checks and physical device acceptance remain separate.
