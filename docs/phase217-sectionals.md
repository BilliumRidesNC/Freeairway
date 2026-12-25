# Phase 2.17 sectional expansion

Ground test only. The 53 entries in scripts/sectionals.json track the December 24, 2026 FAA sectional inventory. A product name does not imply usable coverage. Only reviewed rectangles in regional_tiles.CUTS with pinned source hashes can enter this pilot. Split and inset products need a separate review before ingestion. The pilot leaves the production cycle publisher and the existing client catalog unchanged.

## Android test

1. Extract both files from the validation ZIP. Install FreeAirway-217.apk. Keep tennessee.fapack on the phone.
2. With Georgia installed, center on Atlanta and switch between Street, Satellite and FAA sectionals. Check that the center and zoom stay fixed. Repeat outside installed coverage and check the warning.
3. Open Layers → Regional charts → East Tennessee → Import. Choose tennessee.fapack from the same ZIP. Use View chart to center explicitly.
4. Pan from northwest Georgia to Chattanooga, then northeast toward Knoxville. Check the overlap at several zooms. Compare lettering, grids and symbols with the corresponding FAA chart. A successful pixel audit cannot establish registration.
5. Restart offline, check the same area, then remove the pack. Verify the Georgia chart and saved route remain intact.

The test pack covers 34.90–36.05 N and 85.65–83.40 W. It adds imagery only. Tennessee airport search, airspace and weather datasets are outside this change. Import-only imagery drops out when the active edition changes. Remove it first to reclaim disk space. Automatic refresh continues for the original catalog.

## Before wider rollout

Review seams and geographic alignment on device. Publish separate, versioned pack indexes with checksums for approved regions. Keep the legacy feed intact and fetch indexes for selected areas only. Test interrupted migration, expiry and storage recovery before enabling additional automatic downloads.
