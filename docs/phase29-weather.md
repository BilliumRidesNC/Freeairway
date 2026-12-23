# Phase 2.9 — Flight weather ground test

- Route and selected airport access to a separate station weather view. Existing METAR map and saved route calculations are unchanged.
- Explicit refresh of station METAR and TAF (up to 30 unique four-letter stations), with no invented nearby weather reports. Raw forecast, issuance and validity timestamps; cancellation, unknown, expired, future and cached labels. No forecast-derived flight categories or ETA forecasts.
- NOAA legacy FD low-level winds/temperature raw tables for Southeast and Northeast, with 06/12/24-hour products. Retrieval time is not forecast validity. Inspect the original header; no automatic wind transfer or route interpolation.
- Demo mode disables requests and cannot generate synthetic TAFs or FD reports. No forecasts persisted to disk. A failed TAF request keeps a previously retrieved report only as marked cache; successful empty responses clear it. Failed FD retrieval clears the previous table.
- Manual requests limited to one per product per minute while the page remains open. No periodic network requests.
- Source: https://aviationweather.gov/data/api/ ; endpoints /api/data/taf and /api/data/windtemp. Live behavior must be tested on device. This is not a complete briefing and provides no route corridor/ETA forecast, turbulence/icing/SIGMET/G-AIRMET, NOTAM/TFR, or flight suitability determination.
- Test: selected KGSO or KATL, route KGSO–KCLT–KATL, airport without report, demo mode, expired/missing/cached mock cases, raw FD table, failure mode, and unchanged navlog. Verify actual report against AWC during ground tests only.
