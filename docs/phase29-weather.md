# Phase 2.9 — Flight weather ground test

- Route and selected airport access to a separate station weather view. Existing METAR map and saved route calculations are unchanged.
- Explicit refresh of station METAR and TAF (up to 30 unique four-letter stations), with no invented nearby weather reports. Raw forecast, issuance and validity timestamps; cancellation, unknown, expired, future and cached labels. No forecast-derived flight categories or ETA forecasts.
- NOAA discontinued CONUS FD tables with the NAM retirement (NWS SCN 26-47, November 3, 2026). Removed legacy API integration and replaced with an explicit external browser link to https://aviationweather.gov/gfa/. Native gridded winds, temperature and automatic navlog input remain deferred; no inferred wind data.
- Demo mode disables requests and cannot generate synthetic TAFs or wind reports. No forecasts persisted to disk. A failed TAF request keeps a previously retrieved report only as marked cache; successful empty responses clear it.
- Manual requests limited to one station refresh per minute while the page remains open. No periodic network requests.
- Source: https://aviationweather.gov/data/api/ ; endpoints /api/data/taf  (legacy /api/data/windtemp is no longer used). Live behavior must be tested on device. This is not a complete briefing and provides no route corridor/ETA forecast, turbulence/icing/SIGMET/G-AIRMET, NOTAM/TFR, or flight suitability determination.
- Test: selected KGSO or KATL, route KGSO–KCLT–KATL, airport without report, demo mode, expired/missing/cached mock cases, official GFA external link, failure mode, and unchanged navlog. Verify actual report against AWC during ground tests only.
