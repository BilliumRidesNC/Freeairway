# Phase 2.1 navigation verification

The current planner retains the existing spherical Earth model (radius
3440.065 NM), rather than changing distances in saved plans. Course is the
initial true great-circle course, rounded to a whole degree. Coincident and
antipodal points have no unique course and show a dash.

Independent numerical fixtures were generated with PROJ via Python
`pyproj.Geod(a=3440.065*1852, f=0).inv(lon1, lat1, lon2, lat2)`.
The test coordinates are synthetic, not a recommended flight path.
For example (35°N, 80°W) → (36°N, 79°W) yields 77.42044313389336 NM and
38.860270806043566° initial true course. The corresponding WGS84 ellipsoidal
reference is 77.38746122126511 NM and 38.98534584928473°; that difference is
a model limitation, not an implementation error.

The time and cruise fuel example checks the documented FAA PHAK chapter 16
example (400 NM, 100 kt in still air, 5 GPH; 4 hours and 20 gallons).
Source: https://www.faa.gov/sites/faa.gov/files/18_phak_ch16.pdf (p. 16-12).

These are software regression checks, not operational-flight validation.
The estimates exclude wind, magnetic variation, taxi, climb and reserves;
they are not headings or required fuel. Actual planning also needs aircraft
performance, current weather, official chart data, airspace and terrain checks.

Ground test: verify the navlog leg cards and labels, fractional KTAS/GPH on
switching tabs or restarting, zero/blank inputs hiding estimates, leg
highlighting, and narrow-screen readability. Confirm that the prior Phase 1
route and weather behaviors remain unchanged.
