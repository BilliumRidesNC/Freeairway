# Phase 2.2 — Charlotte sectional preview (ground test only)

This branch adds the first limited offline chart layer using the FAA's
Charlotte sectional GeoTIFF, not an imitation chart or third-party tile feed.
The next cycle is deliberately pinned for upcoming ground testing:
24 December 2026 0901Z to 18 February 2027 0901Z, per the FAA chart legend.

Sources:
- https://www.faa.gov/air_traffic/flight_info/aeronav/digital_products/vfr/
- https://aeronav.faa.gov/visual/12-24-2026/PDFs/Charlotte.pdf
- https://aeronav.faa.gov/visual/12-24-2026/sectional-files/Charlotte.zip

The build script produces XYZ Web Mercator tiles at zooms 7–12 from a
central NC excerpt (west -81.1, south 35.1, east -78.8, north 36.0).
This is not whole-sectional coverage or an independently verified neatline
mask. Outside the pack the map has no aeronautical chart, and does not
silently switch to street imagery. Beyond native zoom, pixels enlarge
without adding detail. No chart is bundled in an ordinary checkout; the
option is disabled until the asset manifest and tile assets are present.
Chart generation uses GDAL and records the source ZIP SHA-256. No backend
or map requests are needed in sectional mode; weather remains separate.
The source edition is a future one until its published activation time.

Ground acceptance gate (do not use for actual flight):
1. Select FAA Charlotte sectional from Layers; check date/status and blank coverage.
2. Compare several well-separated FAA published airport coordinates and
   recognizable chart graticule intersections against independent current
   source data. Include near each of the four excerpt edges. Record discrepancies.
3. Compare chart legibility to the FAA original at normal and maximum useful zoom.
4. Plot an example route and confirm airport markers, leg selection, route editing,
   and switch back to street/satellite; check narrow-screen layout and rotation.
5. Force-stop and reopen in airplane mode, select sectional, pan/zoom within
   coverage and beyond it; verify no false chart imagery or missing-tile crash.
6. Check not-yet-effective and expired labels using unit tests; confirm date warning
   remains visible on-device and that official data verification warning is clear.

No operational validation, independent positional tolerance, full chart
neatline/legend treatment, cycle update mechanism, IFR chart layer, or full
coverage is claimed. Those are separate gates before any operational release.
The branch build workflow is temporary and must be removed before merge.

## Alignment follow-up

Airport and navaid glyph centers use the geographic marker center even when
labels are enabled. The regression widget test verifies both 12 and 14 pixel
symbols with and without labels. This corrects the previous visible offset
between the symbol and the route endpoint without modifying coordinates.

A chart-enabled validation build now produces the **Charlotte-chart-ground-review**
artifact: original source-raster and generated XYZ tile crops with crosshairs,
plus a JSON coordinate report. Six airport coordinates (KHBI, KJQF, KSCR,
KVUJ, KEXX, KRUQ) are compared to the separately published FAA effective
26 November 2026 data on AirNav (source URLs in the report). Both data
products ultimately originate from FAA; the comparison detects importer or
rounding errors, not underlying survey errors. Four additional near-edge
control crops check raster availability. Coordinate-to-tile position uses a
direct Web Mercator XYZ formula independent of the tile generator. The
source crop uses its original GDAL georeferencing. Visual comparison and
physical-device marker testing remain necessary; no operational positional
accuracy tolerance is asserted. The red crosshair is review annotation only.
