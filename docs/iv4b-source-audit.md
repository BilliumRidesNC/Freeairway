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

The elevation-only rebuild at eb817d6d changed exactly those 3,278 fields.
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

## Follow-up comparison and implementation

The subsequent catalog keeps the same 19,727 canonical IDs, positions and
weather index. The comparator checks the new metadata against the same FAA
inputs. A catalog can match this source without the source guaranteeing current
availability or the UI functioning on a particular device.

- The national manifest now maps 2,588 distinct FAA local airport IDs to their
  published canonical IDs. All 435 overlaps with VOR-family IDs require a choice.
  Selection can load a hidden region without enabling its markers. A failed
  lookup of either candidate leaves the route unchanged. Route persistence
  continues using canonical IDs, without interpreting them as local aliases.
- Public use, restriction flag and published operational status are separate
  fields for all 773 navaids. Public-use records can still have restrictions.
  A missing or non-public use designation prevents adding a new point. Preserve
  existing route points with a warning. Suppress the non-public frequency in
  AIRPORT. TQQ is the non-public case in this cycle.
- Preserve the airport frequency range of 100–400 and flag omitted services.
  07AL has a CTAF value of 34.5 outside that range. Do not substitute another
  service or present the omission as evidence there is no published assignment.
- Show elevation in feet MSL, all reported surface codes and the longest
  physical length across surfaces. The paved marker requires at least one
  unambiguously paved runway. Seven fields previously marked paved moved to
  Other / unclassified because ASPH-TRTD or CONC-TRTD alone could not support
  a paved label. This conservative classification is a product decision.
  Of 4,698 public-use airport records, 3,758 are in the paved category, 891
  unpaved and 49 unclassified. Other facility types have separate categories.
  The marker filter does not remove search, selected or route points.

## Android ground acceptance pending

Use the next verified build with the matching cycle. Keep previous route data.

1. With NC disabled, search GSO and cancel. Confirm no route edit. Repeat and
   choose KGSO, then GSO. Restart and verify both IDs and types in order.
   Check that exact KGSO resolves directly. Repeat with HNL and PHNL, then
   verify ANC resolves to PANC. No state preference should change.
2. Compare KGSO elevation (925.5 ft MSL) and KHBI physical maximum (5,501 ft).
   Verify that KHDL lists ASPH and TURF, and F82 remains unclassified. Exercise
   paved, unpaved, other and route-only marker filters and large text.
3. Check TQQ via search and map tap. Require a non-public warning with no new
   route addition. Check a pre-existing TQQ in a controlled restoration fixture.
   Compare a public restricted navaid such as GSO. Check 07AL for an omitted
   CTAF warning with no invented frequency.
4. Run the full Android generated-data suite. Record build, revision, actual
   and expected outcomes. These steps do not authorize flight use.

## Reproduction

From the repository root with Python 3.11 or newer, use an isolated checkout.
Download the three archives to a temporary directory using the names below.
The comparator checks SHA-256 against docs/phase211-regional-lock.json and checks
row cycles. It reads the sources independently of the importer. The original
8501 comparison should fail on the missing elevations and the newer fields
absent from that APK. Review items print separately from field mismatches.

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
