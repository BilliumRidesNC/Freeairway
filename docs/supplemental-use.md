# Supplemental use and loss of current data

**Permanent requirement, adopted December 31, 2026.** Applies in all modes and
release channels. The [product requirement](../README.md#permanent-product-requirement)
continues after the ground-test phase. Ground-only restrictions still apply
to current candidates. Record evidence against these checks before claiming
support for live restrictions. Build 8501 has no live TFR or MOA status feed.

## What the pilot must see

Keep the advisory role visible in onboarding and planning. Map and NAVLOG
must both show a persistent, text-based warning when current restrictions
cannot be verified. Repeat the limitation in route review. It must survive
tab changes, a collapsed panel, filters, pan and zoom, backgrounding and
restart. A dismissible notice, color or connectivity icon alone is insufficient.
Keep the warning readable with larger fonts and accessibility services.

Example when an earlier complete refresh exists and connectivity was lost

> **OFFLINE — AIRSPACE STATUS UNVERIFIED**  
> Last successful update 2026-12-31 14:32 UTC  
> New or amended restrictions may exist. Verify with Flight Service or ATC.

Use the actual timestamp, including the date. Distinguish these states.

| Condition | Required behavior |
| --- | --- |
| Unsupported feed or no successful update | Show “Airspace status unavailable” and “No verified update.” Never fabricate a timestamp or assume an empty result. |
| Local-only mode | Show “Online services off — airspace status unverified.” Do not send requests. |
| Offline or interrupted refresh | Retain known restrictions and their source times with a visible cached label. Warn immediately, even for a recent cache. |
| Network available, refresh failed or stale | Show “Airspace status unverified” with the reason and last successful update. An online icon does not indicate fresh data. |
| Partial, malformed or unmappable notices, missing regions or unknown applicability | Identify gaps and affected legs. Keep readable notice text available. Do not treat omitted geometry as absence of a restriction. |
| Complete, current refresh | Clear the affected warning only after validating the response, timestamp and relevant coverage. Keep the advisory limitation and last successful update visible. |

Track each source independently. An updated METAR does not reset TFR age.
Retain actual observation times for weather. Do not infer MOA inactivity from
a missing schedule. Cached charts and static boundaries retain their own
edition and expiry warnings. Keep saved routes, calculations and downloaded
charts usable offline without presenting dynamic data as current. Demo data
must stay labeled and must never satisfy a live check.

Use provider-specific, documented freshness limits before enabling a feed.
Treat an invalid clock, unknown age or incomplete synchronization as unverified.
Re-evaluate after route changes, on resume and as time passes. A reconnect,
an attempted refresh, a partial response, a successful but unrelated endpoint
or an old response arriving late cannot clear a warning. Preserve known notices
until their applicable expiry or verified replacement or cancellation. A cached
notice expiring cannot establish the absence of a new restriction.

## Mandatory acceptance scenario

Use simulated data and a controlled clock for KGSO to KATL. Exercise on an
Android device during ground testing. No operational flight is needed.

1. Start with a complete, current snapshot. Confirm the source time on both
   surfaces. Lose connectivity halfway along the simulated route.
2. Introduce a new TFR ahead of the simulated aircraft at the provider. The
   disconnected app cannot know about it. Both screens must warn immediately
   on loss of connectivity, without suggesting that the route is clear.
3. Change tabs, collapse the panel, toggle layers, pan, restart offline and
   advance beyond the freshness limit. Preserve the warning and last good time.
4. Reconnect, then inject a timeout, a partial response, a stale response
   and a successful weather-only update. None may restore verified status.
5. Deliver a valid complete update containing the TFR. Verify the notice,
   affected route leg, altitude limits, effective UTC periods and source time.
   Replay an older response and verify it cannot remove the new notice.
6. Test an amendment, cancellation, delayed update while still online,
   first launch offline, local-only mode and demo mode. Record actual results,
   device, build and timestamps. Any false assurance blocks acceptance.

FAA references for review include the [AIM on in-flight information](https://www.faa.gov/Air_traffic/publications/aim_html/chap7_section_1.html)
and [SUA and TFR display limitations](https://sua.faa.gov/sua/ListHelp.html).
These acceptance criteria are FreeAirway product decisions.
