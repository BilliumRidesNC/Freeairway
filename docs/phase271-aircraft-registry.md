# Phase 2.7.1 — Smart aircraft registration (ground-test preview)

Stacked on Phase 2.7 (PR #12); do not merge before that PR is approved and merged.
Identity lookup is not a performance profile service.

Source:
- FAA daily releasable aircraft registry: https://www.faa.gov/licenses_certificates/aircraft_certification/aircraft_registry/releasable_aircraft_download
- Schema: https://registry.faa.gov/database/ardata.pdf

CI downloads the registry archive into runner temporary storage, joins MASTER to ACFTREF and ENGINE, and produces nine gzip JSON shards in assets/data. Only status V, valid exact US registration syntax, unambiguous tails with resolved make/model and serial are included. Technical allowlist: N-number, aircraft make/model, serial, manufacture year if present, recorded engine make/model if present, FAA model code, master ZIP member date (file timestamp, not registration verification). No owner names, addresses, raw registry archive, performance data or user lookups are distributed or sent to a server. Coverage is intentionally conservative; absence is not a registration-status determination. The app reads one shard off the UI isolate; if missing/corrupt, manual entry remains available. No runtime network or paid API; the snapshot updates when a new APK is built, not automatically on existing devices. Size and build reliability must be measured in CI. The FAA's current data may differ and tail numbers can be reassigned.

Fuel > New aircraft > optional N-number > Look up aircraft > verify the result > Use aircraft identity. Only a blank aircraft name is populated; the complete identity and source date are saved separately. Pilot enters all performance numbers and notes manually. Existing profiles remain compatible; editing can remove a registry link without changing performance values. No overwrite of existing performance, no actual fuel assumption, no guessed performance. Future Phase 2.7.2 may add documented manufacturer templates, with exact configuration matching and explicit pilot review.

Acceptance (ground test):
- Enter a known tail from the FAA current inquiry; compare exact manufacturer, model, serial, year/engine where recorded, source date. Apply identity and see profile name filled; confirm performance remains blank.
- Enter a malformed N-number and a known absent tail. Manual creation must remain available. A match must be explicitly applied; typing another tail before applying clears it.
- Enter manual name before selecting identity; name is preserved. Confirm saved registration survives restart and edit; remove link and verify manual values unchanged.
- Test airplane mode: lookup should work because the APK contains the pack. Test missing pack in development: clear unavailable message, manual entry.
- Repeat Phase 2.7 fuel, navlog, chart/map ground-test regression checklist before merge.
