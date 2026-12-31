# IV-3C • METAR accuracy and interpretation

Ground validation of the station summaries used by FreeAirway. The original observation remains available for inspection. A category is a weather summary, never flight authorization.

## Reference cases

Use the [Aviation Weather Center GFA legend](https://aviationweather.gov/gfa/help/?tab=tutorial) and the [FAA AIM, chapter 7](https://www.faa.gov/air_traffic/publications/atpubs/aim_html/chap7_section_1.html) for independent expectations. Read the most restrictive row first.

| Category | Ceiling in feet AGL | Prevailing visibility in statute miles |
| --- | --- | --- |
| LIFR | Below 500 | Below 1 |
| IFR | 500 to below 1,000 | 1 to below 3 |
| MVFR | 1,000 through 3,000 | 3 through 5 |
| VFR | Above 3,000 or confirmed no ceiling | Above 5 |

Either component can lower the category. Require both components to be supported by the report and agreement with the provider category before displaying it. Missing evidence or disagreement leaves the category unavailable. This conservative check is limited to observations with supported SM groups. Metric-only reports and CAVOK do not get inferred categories.

- Compare the raw station and UTC day, hour and minute with the structured fields. Use observation time for age. The inclusive 90-minute age and five-minute future tolerance are app policy.
- Check the lowest broken, overcast or vertical visibility layer. Compare raw and decoded layers, including a separate vertical visibility field. Unknown heights cannot establish clear skies. Keep remarks separate.
- Check calm, variable and gusting winds in knots. Compare altimeter pressure with A or Q groups using [NIST pressure conversion](https://www.nist.gov/pml/owm/metric-si/unit-conversion/pressure-and-gas-flow-unit-conversions). Preserve A-group hundredths when the hPa value agrees. Unsupported fields stay unavailable.
- Reject contradictory latest rows in either order. Across refreshes, permit an explicit correction. Reject bad station identities and excessive future times without resetting the age of cached observations. A usable neighbor in the same batch must survive a station-specific error.

## Reproduction

Run `flutter test test/iv3c_metar_test.dart test/shared_weather_page_test.dart` in the configured project, followed by the full Android validation workflow with generated datasets. Test observations are synthetic. They exercise decisions deterministically and do not establish provider uptime or performance on a phone.

IV-3F retains physical-device comparison of current raw reports, station colors, the weather page, offline recovery and the incident tracked in [#43](https://github.com/BilliumRidesNC/Freeairway/issues/43).
