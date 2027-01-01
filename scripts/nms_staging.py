"""One-shot, staging-only NMS transport check. No pilot or production use."""
import base64
import getpass
import http.client
import json
import re
import ssl
import sys
import time
import warnings
from datetime import datetime, timedelta, timezone
from urllib.parse import urlencode

HOST = "api-staging.cgifederal-aim.com"
BASE = "/nmsapi/v1"
UTC = timezone.utc


class Stop(Exception):
    """Only fixed diagnostics and numeric HTTP statuses may be printed."""


def request(method, path, headers, body=None):
    # HTTPSConnection validates TLS by default and never follows redirects.
    context = ssl.create_default_context()
    context.keylog_filename = None
    conn = http.client.HTTPSConnection(HOST, timeout=20, context=context)
    try:
        conn.request(method, path, body=body, headers=headers)
        response = conn.getresponse()
        if response.status != 200:
            raise Stop(f"HTTP {response.status}. Stopped without retry or redirect.")
        limit = 8 * 1024 * 1024 if path.startswith(BASE + "/notams?") else 65536
        if response.length is not None and response.length > limit:
            raise Stop("Response exceeds diagnostic limit.")
        raw = response.read(limit + 1)
        if len(raw) > limit or response.length not in (0, None):
            raise Stop("Oversized or incomplete response.")
        return raw
    finally:
        conn.close()


def unique_keys(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise Stop("Duplicate JSON key.")
    return result


def invalid_number(_):
    raise Stop("Non-finite JSON number.")


def decode(raw):
    obj = json.loads(raw.decode("utf-8"), object_pairs_hook=unique_keys,
                     parse_constant=invalid_number)
    if not isinstance(obj, dict):
        raise Stop("Expected a JSON object.")
    return obj


def bearer(raw):
    obj = decode(raw)
    token = obj.get("access_token")
    ttl = obj.get("expires_in")
    if (obj.get("status", "approved") != "approved" or "error" in obj
            or not isinstance(token, str) or not re.fullmatch(r"[A-Za-z0-9._~+/-]+=*", token)
            or not re.fullmatch(r"[0-9]{1,9}", str(ttl)) or int(ttl) < 60):
        raise Stop("Unexpected token response or insufficient lifetime.")
    return {"Authorization": "Bearer " + token}


def utc_timestamp(value):
    if not isinstance(value, str) or not re.fullmatch(
            r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,6})?Z", value):
        raise Stop("Expected UTC timestamp.")
    return datetime.fromisoformat(value[:-1] + "+00:00")


def summarize(raw):
    """Check structure only. Do not infer active status or TFR coverage."""
    obj = decode(raw)
    data = obj.get("data")
    if (obj.get("status") != "Success" or "error" in obj or obj.get("errors", []) != []
            or not isinstance(data, dict) or not isinstance(data.get("geojson"), list)
            or "url" in data or "aixm" in data):
        raise Stop("Expected a successful inline GeoJSON response without errors.")
    rows = data["geojson"]
    counts = dict(rows=len(rows), fdc=0, cancel_times=0, cancel_messages=0,
                  replacements=0, missing_geometry=0)
    for feature in rows:
        if not isinstance(feature, dict) or feature.get("type") != "Feature":
            raise Stop("Unexpected GeoJSON feature.")
        props = feature.get("properties")
        core = props.get("coreNOTAMData") if isinstance(props, dict) else None
        item = core.get("notam") if isinstance(core, dict) else None
        if not isinstance(item, dict) or any(
                not isinstance(item.get(k), str) or not item[k].strip()
                for k in ("id", "classification", "type")):
            raise Stop("Missing NOTAM identity or type.")
        if item["type"] not in ("N", "R", "C"):
            raise Stop("Unrecognized NOTAM type.")
        utc_timestamp(item.get("lastUpdated"))
        if item.get("cancelationDate") is not None:
            utc_timestamp(item["cancelationDate"])
            counts["cancel_times"] += 1
        counts["fdc"] += item["classification"] == "FDC"
        counts["cancel_messages"] += item["type"] == "C"
        counts["replacements"] += item["type"] == "R"
        counts["missing_geometry"] += not feature.get("geometry")
    return counts


def run(key, secret, *, pause=time.sleep, clock=lambda: datetime.now(UTC)):
    stage = "token"
    try:
        if not key or not secret or ":" in key or any(c.isspace() for c in key + secret):
            raise Stop("Invalid credential entry.")
        basic = base64.b64encode((key + ":" + secret).encode("ascii")).decode("ascii")
        auth = bearer(request("POST", "/v1/auth/token", {
            "Authorization": "Basic " + basic,
            "Content-Type": "application/x-www-form-urlencoded",
        }, b"grant_type=client_credentials"))
        stage = "ping"
        pause(1.1)
        ping = request("GET", BASE + "/ping", auth)
        # Ping has no OpenAPI response schema. A 200 alone cannot pass this run.
        if ping.lstrip().startswith(b"<"):
            raise Stop("Unexpected markup.")
        if ping.lstrip().startswith(b"{"):
            obj = decode(ping)
            if ("error" in obj or obj.get("errors") or
                    str(obj.get("status", "ok")).lower() in ("failure", "error", "failed")):
                raise Stop("Ping reported an error.")
        stage = "delta"
        pause(1.1)
        since = clock().astimezone(UTC) - timedelta(minutes=4)
        query = urlencode({"lastUpdatedDate": since.strftime("%Y-%m-%dT%H:%M:%SZ")})
        raw = request("GET", BASE + "/notams?" + query,
                      {**auth, "nmsResponseFormat": "GEOJSON"})
        counts = summarize(raw)
    except Stop as exc:
        return 1, f"STOP staging {stage}: {exc}"
    except (OSError, http.client.HTTPException, ValueError, RecursionError):
        return 1, f"STOP staging {stage}: transport, TLS or decoding error."
    note = "shape checked" if counts["rows"] else "empty result, record shape untested"
    return 0, f"STAGING ONLY | token OK | ping HTTP 200 | delta {note} | " + json.dumps(counts)


def main():
    if sys.argv[1:] != ["--staging"] or not sys.stdin.isatty():
        print("No calls made. See docs/iv4c3-nms.md for the interactive staging check.")
        return 2
    print("Ground test only. Use accepts the NMS terms. One delta per 3 minutes maximum.")
    print("Only proceed if authorized and no other client is polling. Host:", HOST)
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", getpass.GetPassWarning)
            key = getpass.getpass("Staging KEY (hidden): ")
            secret = getpass.getpass("Staging SECRET (hidden): ")
        code, message = run(key, secret)
        print(message)
        return code
    except (KeyboardInterrupt, EOFError, getpass.GetPassWarning, OSError):
        print("Stopped. Interactive terminal required.")
        return 2
    except Exception:
        # Never print local variables, remote errors or credential-bearing headers.
        print("Stopped. Unexpected diagnostic failure.")
        return 1


if __name__ == "__main__":
    sys.exit(main())
