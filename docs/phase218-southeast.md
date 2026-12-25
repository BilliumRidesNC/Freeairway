# Phase 2.18 ground test

The six optional downloads are partial sectional excerpts. They do not expand the airport database, live weather stations or vector airspace. Always check chart dates. No operational use.

## Device checks

1. Install the APK over 2.17. Under Layers → Regional charts → New Southeast, verify any previous East Tennessee import reopens offline. Repair it with Download if marked damaged.
2. Download Alabama, Gulf Coast, North Florida, Central Florida and Kentucky as needed. Check the free space estimate before each download. Cancel one and retry. Verify unrelated packs stay installed.
3. Use View chart, then pan across Georgia–Alabama, Alabama–Gulf Coast, North–Central Florida and Tennessee–Kentucky. Compare labels, grids and edges against the same FAA edition. Report missing imagery inside the stated windows separately from the gray area outside them.
4. With a downloaded area centered, choose Street or Satellite and enable airplane mode with Wi-Fi off. Use sectional should retain center, route and zoom. Outside local coverage the prompt should instead open Charts. Dismiss the prompt and confirm the small coverage summary remains.
5. Force stop the app offline, reopen and check a newly downloaded pack. Reconnect and use Check now. Updates run on Wi-Fi while the app is open, subject to the automatic update setting. Demo mode disables cycle updates.

## Coverage limits

| Pack | West | South | East | North |
|---|---:|---:|---:|---:|
| East Tennessee • Chattanooga to Knoxville | -85.65 | 34.9 | -83.4 | 36.05 |
| Alabama • Huntsville to Montgomery | -87.85 | 32.06 | -85.1 | 35.1 |
| Gulf Coast • Pensacola & Dothan | -87.85 | 30.12 | -84.82 | 32.09 |
| North Florida • Tallahassee to Jacksonville | -84.86 | 29.45 | -80.72 | 30.7 |
| Central Florida • Orlando & Daytona | -83.35 | 28.12 | -80.45 | 29.6 |
| Kentucky • Lexington & Cumberland | -84.9 | 36.025 | -82.95 | 38.6 |

## Release procedure

The original VFR cycle job continues publishing the core and nine optional regions. The Southeast job reads its verified catalog, checks dates, rebuilds the six excerpts from the same source digests and publishes a separate se218-YYYYMMDD prerelease. The bundled December edition uses the original pinned chart release. Old and new clients can fetch the same original pack files. New clients request the expanded catalog and only download the core and previously installed or damaged packs on rollover.

The app retains the previous edition when the new catalog is unavailable or a download fails. The expiry warning stays visible. A pending cycle can be retried with Check now. A source change, new inset, missing overlap or size limit failure requires review before changing any digest, crop or limit. Grid sampling detects transparent pixels, not geographic misregistration.
