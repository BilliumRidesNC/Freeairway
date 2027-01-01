"""NMS staging contract checks. Only synthetic responses and in-memory sockets."""
import io
import json
import ssl
import unittest
from contextlib import redirect_stdout
from datetime import datetime, timezone
from unittest.mock import patch

from scripts import nms_staging as nms


def response(body, status=200, length=None):
    if not isinstance(body, bytes):
        body = json.dumps(body).encode()
    length = len(body) if length is None else length
    return (f"HTTP/1.1 {status} Test\r\nContent-Length: {length}\r\n"
            "Content-Type: application/json\r\n\r\n").encode() + body


def feature(**fields):
    item = dict(id="NMS_ID_0000000000000001", classification="FDC",
                type="N", lastUpdated="2026-12-31T23:59:20.000Z")
    item.update(fields)
    return dict(type="Feature", properties={"coreNOTAMData": {"notam": item}},
                geometry=None)


def delta(*rows):
    return dict(status="Success", data={"geojson": rows})


TOKEN = response(dict(access_token="fixture.bearer", expires_in="1799", status="approved"))
PING = response(b"pong")


class Wire:
    """Exercise http.client framing and parsing without DNS or an external socket."""
    def __init__(self, raw):
        self.raw = raw
        self.sent = bytearray()

    def makefile(self, mode):
        return io.BytesIO(self.raw)

    def sendall(self, data):
        self.sent.extend(data)

    def close(self):
        pass


class NmsStagingTest(unittest.TestCase):
    def check_wire(self, *replies):
        self.wires = []
        self.waits = []

        def connect(conn):
            self.assertEqual(conn.host, "api-staging.cgifederal-aim.com")
            self.assertEqual(conn.port, 443)
            self.assertTrue(conn._context.check_hostname)
            self.assertEqual(conn._context.verify_mode, ssl.CERT_REQUIRED)
            conn.sock = Wire(replies[len(self.wires)])
            self.wires.append(conn.sock)

        with patch.object(nms.http.client.HTTPSConnection, "connect", connect):
            code, msg = nms.run("client", "secret", pause=self.waits.append,
                                clock=lambda: datetime(2027, 1, 1, 0, 2, tzinfo=timezone.utc))
        self.assertEqual(len(self.wires), len(replies))
        for sensitive in ("client", "secret", "fixture.bearer", "Y2xpZW50OnNlY3JldA==", "NMS_ID_"):
            self.assertNotIn(sensitive, msg)
        return code, msg

    def test_exchange_across_midnight(self):
        code, msg = self.check_wire(TOKEN, PING, response(delta(feature())))
        self.assertEqual(code, 0)
        self.assertIn('"fdc": 1', msg)
        token, ping, query = [bytes(w.sent) for w in self.wires]
        self.assertTrue(token.startswith(b"POST /v1/auth/token HTTP/1.1"))
        self.assertIn(b"Authorization: Basic Y2xpZW50OnNlY3JldA==", token)
        self.assertIn(b"Content-Type: application/x-www-form-urlencoded", token)
        self.assertTrue(token.endswith(b"\r\n\r\ngrant_type=client_credentials"))
        self.assertTrue(ping.startswith(b"GET /nmsapi/v1/ping HTTP/1.1"))
        for request in (ping, query):
            self.assertIn(b"Authorization: Bearer fixture.bearer\r\n", request)
            self.assertNotIn(b"Basic ", request)
        self.assertIn(b"nmsResponseFormat: GEOJSON\r\n", query)
        self.assertTrue(query.startswith(
            b"GET /nmsapi/v1/notams?lastUpdatedDate=2026-12-31T23%3A58%3A00Z HTTP/1.1"))
        self.assertEqual(self.waits, [1.1, 1.1])

    def test_cancellation_timestamp_is_separate_from_cancel_message(self):
        rows = [feature(cancelationDate="2027-01-01T00:00:00Z"),
                feature(id="other", classification="INTL", type="C"),
                feature(id="third", classification="INTL", type="R")]
        counts = nms.summarize(json.dumps(delta(*rows)).encode())
        self.assertEqual(counts, dict(rows=3, fdc=1, cancel_times=1,
                                     cancel_messages=1, replacements=1, missing_geometry=3))

    def test_empty_is_inconclusive(self):
        code, msg = self.check_wire(TOKEN, PING, response(delta()))
        self.assertEqual(code, 0)
        self.assertIn("record shape untested", msg)

    def test_non_inline_responses_and_errors(self):
        for obj in [dict(status="Failure", data={"geojson": []}),
                    dict(delta(), errors=[{"message": "secret"}]),
                    dict(status="Success", data={"checklist": []}),
                    dict(status="Success", data={"url": "secret"}),
                    dict(delta(), data={"geojson": [], "url": "secret"}),
                    dict(status="Success", data={"geojson": {}}), {}]:
            with self.subTest(obj=obj):
                self.assertEqual(self.check_wire(TOKEN, PING, response(obj))[0], 1)

    def test_bad_row_invalidates_whole_response(self):
        for bad in (None, {}, feature(id=""), feature(type="X"),
                    feature(lastUpdated="2027-01-01"), feature(cancelationDate="invalid")):
            result = self.check_wire(TOKEN, PING, response(delta(feature(), bad)))
            self.assertEqual(result[0], 1)
            self.assertNotIn("rows", result[1])

    def test_ping_error_stops_before_delta(self):
        for ping in (b"<html>", {"status": "Failure"}, {"error": "secret"}):
            code, msg = self.check_wire(TOKEN, response(ping))
            self.assertEqual(code, 1)
            self.assertIn("ping", msg)

    def test_bad_token_never_used(self):
        for token in ("", None, "test\r\nheader", "bad token"):
            self.assertEqual(self.check_wire(response(
                dict(expires_in=1799, access_token=token)))[0], 1)
        for ttl in (0, -1, "12", "1799.0", None):
            self.assertEqual(self.check_wire(response(
                dict(expires_in=ttl, access_token="fixture.bearer")))[0], 1)

    def test_non_200_no_retry_or_redirect(self):
        for status in (301, 307, 400, 401, 403, 429, 500, 503):
            failure = response(b"secret", status)
            for seq in [(failure,), (TOKEN, failure), (TOKEN, PING, failure)]:
                code, msg = self.check_wire(*seq)
                self.assertEqual(code, 1)
                self.assertIn(str(status), msg)

    def test_malformed_oversize_and_truncation(self):
        for raw in [response(b"secret"), response(b'{"status":"Success","status":"Failure"}'),
                    response(b'{"value":NaN}'), response(delta(), length=9000000),
                    response(delta(), length=1024)]:
            self.assertEqual(self.check_wire(TOKEN, PING, raw)[0], 1)

    def test_network_failure_sanitized(self):
        with patch.object(nms, "request", side_effect=TimeoutError("fixture.bearer")):
            code, msg = nms.run("client", "secret")
        self.assertEqual(code, 1)
        self.assertNotIn("fixture.bearer", msg)

    def test_no_unattended_live_mode(self):
        for argv, tty in [(["probe"], True), (["probe", "--production"], True),
                          (["probe", "--staging"], False)]:
            with patch.object(nms.sys, "argv", argv), patch.object(nms.sys.stdin, "isatty",
                    return_value=tty), patch.object(nms, "request") as send, redirect_stdout(io.StringIO()):
                self.assertEqual(nms.main(), 2)
                send.assert_not_called()


if __name__ == "__main__":
    unittest.main()
