# IV-4B • Airport and navaid source comparison

Started December 31, 2026 on the [December 24 NASR cycle](https://www.faa.gov/air_traffic/flight_info/aeronav/aero_data/NASR_Subscription/2026-12-24/).
This is a ground-test data audit. It does not establish current operational status,
permission to use a facility or suitability for any flight.

## Evidence

The accepted 8501 APK passed the original inventory check. A source comparison
then found **3,278 missing elevations** among 18,954 open facility records.
The importer used an integer parser for ELEV. For example, published elevations
925.5 (KGSO), 1,026.2 (KATL) and 670.8 (KHBI) became null. A synthetic regression
reproduced the bug before the correction. The revised importer preserves decimal
feet and whole-foot formatting, including negative values. Missing and invalid
values remain absent. Physical runway lengths retain their separate integer parser.

A fresh local build of the 51 catalog packs changed exactly those 3,278 fields.
A row comparison with 8501 found no other waypoint changes. The five checked-in
packs account for 293 of those fixes. The remaining packs are generated in CI.
The rebuilt catalog passed the checks below. This does not update installed APKs
or verify the AIRPORT screen.

| Comparison | Scope |
| --- | --- |
| Membership | 18,954 open facilities and 773 VOR, VORTAC and VOR/DME records across the states and DC. Check unique canonical IDs, region, kind, ICAO weather reference and unexpected or missing rows. |
| Position | Latitude and longitude within 0.000005 degrees of source per axis for the five-place catalog. |
| Facility data | Numeric elevation and longest positive physical runway length by site and type. This does not test declared distances or usable length. |
| Radio | Compare explicit CTAF/UNICOM assignments by serviced facility, state and type within the importer's 100–400 range. Report out-of-range rows separately. Check navaid frequency and type. |
| Filters | Check public and private airport label consistency and obvious paved conflicts in unpaved labels. Mixed surfaces, ownership, special facilities and device filters need further testing. |

## Open review items

- 435 FAA local airport identifiers also match VOR-family IDs. For example,
  GSO is a VORTAC and KGSO is an airport in the catalog. Exercise exact search,
  labels, hidden regions and saved-route restoration. Never silently substitute
  one kind for another or blindly prepend K.
- The FAA frequency table lists a 34.5 CTAF assignment for military facility
  07AL, outside the current importer range. The field remains absent. Review
  scope and missing-value wording without inventing a replacement.
- TQQ has PUBLIC_USE_FLAG N in the source but appears in the catalog.
  Review handling of non-public navaids and operational limitations. A packaged
  frequency alone says nothing about availability.
- Verify device display and search, edge-case filters and any changes against a
  new generated-data Android candidate. Keep IV-4B open.

## Reproduction

From the repository root with Python 3.11 or newer, use an isolated checkout.
Download the three archives to a temporary directory using the names below.
The comparator checks SHA-256 against docs/phase211-regional-lock.json and checks
row cycles. It reads the sources independently of the importer. The original
8501 comparison should exit with an elevation mismatch. Other review items
print separately from field mismatches.

```sh
python3 -m unittest discover -s test -p 'test_nasr*.py'
work=$(mktemp -d)
for group in APT FRQ NAV; do
  curl -fsSL "https://nfdc.faa.gov/webContent/28DaySub/extra/24_Dec_2026_${group}_CSV.zip" -o "$work/$group.zip"
done
python3 scripts/iv4b_compare.py /path/to/FreeAirway-223E-8501.apk "$work"
```

To compare the regenerated catalog, run the following separately. The national
builder replaces generated assets in the checkout.

```sh
python3 scripts/build_national.py
python3 scripts/iv4b_compare.py assets/data "$work"
```
