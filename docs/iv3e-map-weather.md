# IV-3E • Map and route weather consistency

## Ground validation

Run `python scripts/build_national.py` with the locked NASR inputs, then `flutter test test/iv3e_map_weather_test.dart test/shared_weather_page_test.dart test/weather_corridor_test.dart test/iv3_weather_test.dart`. Use the verified Android workflow for the complete generated-data regression. The tests use the generated station coordinates and synthetic HTTP responses. They exercise app behavior independently of provider availability.

- **Oregon** — Restore KDLS to KLMT from the saved route bundle while local discovery is restricted to Georgia. Check KBDN and KRDM in both directions, exclude KEUG, and verify that pausing blocks requests. Start two fresh station stores. Old snapshot observations stay separate from new reports.
- **Geometry** — Use the displayed Web Mercator legs. Check both inclusive 25 NM edges against an independent latitude offset at 44° N. Cover endpoint caps, short date-line wrap, route additions, reordering, undo and clearing.
- **Atlanta** — Rank 300 local stations around KATL and then KPDK. Keep two route stations, the selected station and two off-route stations outside that allowance. Hold the first HTTP batch pending during the pan. Check all subsequent requests against the new order. Also reverse a synthetic 300-station queue with no change of membership.
- **Shared status** — Check that a successful map refresh clears the route-page METAR warning without reopening it. Keep TAF errors separate. Cross the inclusive 90-minute boundary using a controlled clock and verify that both listeners update without a new request.
- **Limited coverage** — Missing or damaged national station coordinates fall back to loaded packs, with an explicit warning. Marker filters affect local discovery. Route and selected stations remain protected. The available corridor uses the entire station index independently of marker filters.

## Reading diagnostics

Target counts describe the last map refresh. Additions and removals compare the last two distinct station sets. The unresolved removal count records stations with failed or deferred status when they left the set. They did not necessarily recover. A later direct refresh can still retrieve those stations. The report contains counts only.

IV-3F retains a physical restart, airplane mode and reconnection, live comparisons, and the dense-pan retest for [#43](https://github.com/BilliumRidesNC/Freeairway/issues/43). A smaller warning count alone cannot establish recovery.
