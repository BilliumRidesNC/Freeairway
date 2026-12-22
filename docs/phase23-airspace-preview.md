# Phase 2.3: vector airspace ground-test preview

Optional independently toggleable FAA class B/C/D outlines on any base map.
Class B blue solid, C muted magenta solid, D blue dashed. Amber dotted lines
identify FAA exclusion records. Gray dotted rectangle identifies the regional
selection envelope, NOT an airspace boundary. The hot magenta route and
waypoint markers stay above the outlines. Tap a background map location
inside one or more displayed records for separate floor, ceiling, operating
hours and source sector; route-add mode takes precedence.

Source: FAA NASR Class_Airspace.shp effective 2026-12-24 0901Z, expiring
2027-01-21 0901Z. The audit verified NAD83 and 5,625 total records; bounding
box intersection [-84.5,33.5,-75,37] selected 20 B, 29 C, 30 D, 239 E
records. The first preview deliberately omits E (special limit codes need
separate handling) and all special-use airspace. Regional selection retains
full original polygon and interior rings; it does not clip boundaries or
simplify the stored geometry. Rendering uses 0.3 pixel display-only simplification; detail queries retain full source rings. The bundled pack uses lossless gzip compression. Shapes may extend beyond the envelope; coverage is not
complete outside it. No absence of a displayed outline implies unrestricted
airspace. Below zoom 7 boundaries are hidden. No active status or clearance
inference: consult FAA charts, NOTAMs and other official sources.

The audit script records source URL, digest, schema and geometry counts. Build
requires the audited SHA-256, strict class counts, valid geometry and explicit
exclusion flags. Unresolved limits are not guessed. The optional app asset
fails closed if absent or malformed. Validation builds include the prior
Charlotte sectional pack; ordinary builds omit generated data. No backend
or data service is needed. Ground-test only, not operationally validated.

Testing: synthetic import and Dart parser tests cover class selection,
coordinate ordering, holes/multiple polygons, cycle dates and disabled data.
Device testing must cover actual CLT/GSO/INT details, route markers, layer
switching, decluttering, coverage notices and airplane mode.
