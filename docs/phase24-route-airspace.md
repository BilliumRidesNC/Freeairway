# Phase 2.4 route airspace review (ground test only)

Navlog accepts optional session-only cruise altitude in feet MSL. No default
altitude, no snapshot/persistence change. All B/C/D records are reviewed
irrespective of display class filters. When the airspace overlay is enabled,
amber route segments or points show possible or unresolved cruise overlap.
The navlog lists every horizontal encounter, including exclusion records and
records whose cruise altitude is outside the stated MSL limits.

The intersection algorithm clips each displayed Web Mercator straight segment
to the regional envelope and intersects full projected source rings, preserving
holes, multipart polygons, boundary contacts and overlaps. This corresponds to
the map preview, not the spherical navigation-log course or a flown trajectory.
Unsupported polar or date-line-crossing legs are explicitly unreviewed.
An isolate performs geometry work, with route-keyed caching and a generation
guard to discard an old result after edits. Altitude edits do not repeat geometry.

Only numeric FT MSL limits with recognized qualifiers (inclusive/exclusive or
none), and upper Unlimited, are compared. Equality is treated conservatively.
Surface, AGL/SFC, standard-pressure/flight-level, NOTAM, special or unknown
descriptions remain unresolved; no terrain profile, pressure conversion,
operating hours, activation, clearances or climb/descent are inferred.
FAA exclusion records never subtract from other records. A missing intersection
is not unrestricted airspace. Regional B/C/D only; Class E and special-use
airspace are not modeled. Exact FAA cycle warnings remain visible.

Ground test: inspect route through the GSO/INT region; change cruise altitude,
route order, and display filters; confirm overlapping records, partial coverage,
missing optional pack and unsupported route states; check airplane mode,
responsive interactions and no stale highlights when editing. Compare the
preview against official sources. This is not operational validation.
