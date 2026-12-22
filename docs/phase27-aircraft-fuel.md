# Phase 2.7 — aircraft profiles and fuel planning (ground-test preview)

No aircraft manufacturer data, legal reserve defaults or flight suitability claims.
Profiles are locally saved user-entered US-gallon assumptions: name/registration,
optional source, cruise KTAS, cruise GPH, usable capacity, startup/taxi allowance,
extra climb allowance, other/contingency allowance, chosen reserve minutes.
Create/Edit "Save & use" and select profile explicitly apply cruise settings to
the existing navlog; overrides remain editable and visibly labeled. Apply cruise
defaults resets overrides. Use custom cruise and delete leave route values in place,
no active profile. Book is local, versioned and validated; corrupted book is not
overwritten; save errors offer retry. Current cruise inputs survive restart
(including explicitly cleared inputs), preserving legacy route/snapshot behavior.
Departure usable fuel before taxi and wind-basis selection are session-only;
departure fuel is cleared when applying/switching/editing/deleting profiles.

Fuel estimates use existing full-route still-air or complete manual-wind
cruise fuel (explicit user choice; no fallback or partial results). One departure
and one arrival, not fuel stops. Taxi/startup and extra climb/other allowances
are entered in US gallons, not derived climb performance:
burn = cruise + taxi + extra climb + other.
reserve = current cruise GPH × chosen reserve minutes/60.
total = burn + reserve. Compare with usable capacity and user-entered before-taxi
fuel; blank or invalid departure fuel gives no arrival, margin or endurance.
Compare values before rounding. Cruise-equivalent endurance = (departure usable
fuel − taxi − extra climb − other)/cruise GPH, includes reserve and is not an
allowable flight time. No regulatory minimum determination, no legal/safe status,
no integrated climb/descent, alternate, taxi-time, weight/balance or POH model.
Existing still-air bottom summary, wind navlog, saved comparisons and map unaffected.

Reference: FAA PHAK chapter 16
https://www.faa.gov/sites/faa.gov/files/18_phak_ch16.pdf
and chapter 11 https://www.faa.gov/sites/faa.gov/files/13_phak_ch11.pdf
for aircraft-specific performance and planning discussion; not a complete fuel model.

Synthetic unit fixtures: 20 cruise + 1 taxi + 2 extra climb + 1 other = 24 burn,
45 minutes at 10 GPH = 7.5 reserve, total 31.5; 40 usable planned gives 16 estimated
remaining, 8.5 margin and 3.6h cruise-equivalent endurance including reserve.
30 departure gives 1.5 shortfall; 41 above 40 capacity invalid. Test missing values,
invalid wind, capacity/shortfall, explicit 0, CRUD and corrupt JSON.

Device acceptance (artificial ground-test values only):
- Open Fuel, create two fictional aircraft profiles. Save & use; check navlog KTAS/GPH.
- Switch profiles; edit; override navlog TAS/GPH, verify fuel basis and reserve update;
  apply defaults; use custom cruise; delete test profile.
- Set before-taxi usable fuel below/above required and over capacity; verify
  deficits, invalid input and blank/no margin. Change route and verify recompute.
- Select manual wind without valid wind; no total. Enter valid test wind in NAVLOG,
  compare with still-air basis; impossible wind must not substitute still air.
- Restart and test profiles/selection and cruise override persistence; no departure
  quantity or wind-basis selection retained. Check old route, map filters, chart,
  airspace and navlog offline; no network required for fuel planning.

No new cost or service. Await CI, phone testing and owner merge approval.
