# Phase 2.6 — airport visibility and map decluttering

Ground testing only. Filters affect interactive markers, not the published FAA
sectional, enabled-region catalog, search, route restoration, weather requests,
or route calculations. Route and selected waypoints override all marker filters,
even route-only view and disabled regions. VORs remain visible unless route-only.
Preferences use a separate local key and are saved in order, with visible retry.

Default categories: public-use paved and other/unclassified. Public-use unpaved,
private-use airports, heliports, seaplane bases and military airfields are initially
hidden. Show all restores all categories, not disabled regions. Restore defaults
also restores smart label spacing. Smart spacing uses deterministic world pixel
collision checks with route and selected labels always visible; exceptionally
crowded protected labels may overlap. Disabled smart labels show every eligible
marker label. Marker position remains anchored; notices are grouped without
suppressing FAA cycle or regional/coverage warnings.

Data: exact pinned APT CSV archive listed in [NASR provenance](nasr-data.md),
SHA-256 eef99c93e896073f2f8634232346de44ff833cc0a5113ca89cae15daab5a854b.
The 1,114 airport ID and rounded coordinate pairs matched the prior NC/SC/VA
packs one-to-one; existing waypoint values unchanged. Added airportType and
updated manifest file sizes. The importer uses APT_BASE facility use, site type
and ownership plus all joined APT_RWY surfaces, not identifier heuristics.
Military ownership codes MA/MN/MR/CG take priority except explicitly public
joint-use facilities; heliport/seaplane site types next; private use is not
private ownership. Public use with at least one known paved runway takes priority
over unpaved runways. Unpaved requires all reported surfaces explicitly unpaved;
mixed/ambiguous or missing surface data and other facility types are unclassified.
These categories are for display only; they imply no current availability,
permission, landing suitability, or aircraft performance.

Sources: FAA TXT-to-CSV mapping
https://nfdc.faa.gov/webContent/28DaySub/TXT_to_CSV_Mapping.pdf
and FAA Chart Supplement runway-surface legend; source codes were verified on
the pinned CSVs. NC 84 public paved, 18 public unpaved, 243 private-use, 148
heliports, 1 seaplane, 10 military, 7 unknown. SC 59/8/81/50/2/5/4.
VA 62/1/180/120/9/19/3.

Device ground-test:
- Fresh/updated install defaults: public paved + unknown + VOR; private/grass
  markers hidden, but searchable. Route marker stays visible when category hidden.
- Layers: toggle several categories without modal dismissing, show all, restore
  defaults, switch smart labels off/on. Zoom and pan; anchor points must not move.
- Kill/reopen app to test persistence. Route only, selected marker and disabled
  region behavior. Search by name/identifier and restore an existing route.
- Verify street/satellite/sectional and airspace overlays, all data warnings,
  weather, route edits and wind navlog, with airplane mode for offline packs.
- Chart/airspace preview remains limited regional coverage; not flight approved.

No new service or runtime network dependency.
