# IV-4C.3A • NMS staging check

Internal ground testing only. Staging onboarding materials received. The
authenticated check is pending. Production and pilot-facing features remain
disabled. The existing [simulator](iv4c3b-tfr.md) stays separate.

## Run without credentials

From the project root with Python 3.12, run
`python -m unittest discover -s test -p 'test_nms*.py' -v`.
The tests exercise HTTP framing and response parsing in memory. No network,
tokens or files from the onboarding package are required.

## One authorized staging check

1. Use a trusted computer and a reviewed copy of
   [nms_staging.py](../scripts/nms_staging.py). Python 3.12 needs no extra
   packages. Confirm authorization and the current terms before use.
   Use of the service signifies acceptance. Verify the staging host against
   the onboarding package. Resolve any sender or file doubts directly with the
   [NOTAM Service Center](https://www.faa.gov/about/initiatives/notam/faqs).
2. Use only staging credentials. Keep the workbook outside the checkout.
   Never put keys in the app, command arguments, CI, tickets, chat or commits.
   Stop other pollers and allow at least three minutes after any prior delta.
   The script runs once and cannot coordinate with other clients.
3. Run `python -I scripts/nms_staging.py --staging` from the project root
   or `py -3.12 -I nms_staging.py --staging` beside the downloaded file
   on Windows. Enter the workbook KEY and SECRET at the two hidden prompts.
   The workbook password is only for opening that file. Clear the clipboard
   after use if pasting.
4. Record the UTC time, reviewed commit and final summary line only.
   The sequence obtains a temporary token, checks ping HTTP status and
   requests a single four-minute GeoJSON delta. It makes no bulk request,
   follows no redirects and writes no payload or credential files.
   A STOP line names the failed stage. Do not share raw replies or retry in
   a loop. Check credentials and environment for 401, access for 403 and
   polling cadence for 429. Keep certificate checks enabled.

A successful exchange proves only that this staging account can perform
those requests. An empty array leaves record validation open. All counts are
observations of rows and fields, including repeated rows. They do not count
active restrictions. The check does not validate shapes, route coverage,
time applicability, completeness, publication lag or operational accuracy.

## Engineering decisions before any release

- Treat the service terms as controlling where FAQ language differs. Preserve
  legal notices. Redistribution is allowed with limits on how the source
  is described. Do not characterize redistributed results as FAA data.
  Review final labels, derivative displays and retention before release.
  Keep account ownership, liability review and service notices with the owner.
- Use a single server-side collector for any future shared feed. Protect
  credentials and isolate staging IDs and test data from production. Never
  distribute tokens to phones. Use the actual token lifetime. Respect shared
  rate limits across restarts and workers. No production calls in this tool.
- Establish a complete baseline before replaying overlapping deltas. Persist
  a checkpoint only after full validation and atomic storage. Deduplicate
  repeated revisions, quarantine conflicts, and retain earlier warnings on
  failure. A gap beyond the supported lookback requires a new baseline when
  permitted. A partial response or reconnect cannot clear an offline warning.
- Preserve the original identity, text, time fields and unplottable notices.
  Check cancellation timestamps on earlier records as well as explicit
  cancellation messages. A future cancellation is not immediate. Check
  natural expiration locally. Avoid inferring a replacement from similar
  text or a missing record. Test actual payloads before mapping the
  simulator's event model onto the feed.
- Validate coverage against independent references, including event-based
  restrictions. Measure latency, clock skew, interrupted sync, amendments,
  cancellations, unlinked replacements and recovery on KGSO–KATL before
  considering a change to [supplemental-use warnings](supplemental-use.md).
  Production onboarding is a separate decision.
