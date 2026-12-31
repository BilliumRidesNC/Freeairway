// Ground-only tests for IV-3. The transport is always synthetic.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/station_weather.dart';
import 'package:freeairway/services/flight_weather_service.dart';
import 'package:freeairway/services/metar_service.dart';
import 'package:freeairway/services/station_store.dart';
import 'package:http/http.dart' as http;
import 'support/metar_fixture.dart';

final _now = DateTime.utc(2026, 12, 31, 12);

Map<String, Object> _row(String id, int minutesAgo) =>
    fixtureMetar(id, _now.subtract(Duration(minutes: minutesAgo)));

http.Response _json(List<Object> rows) => http.Response(jsonEncode(rows), 200);

StationStore _store(Future<http.Response> Function(Uri) request,
    {DateTime Function()? clock}) {
  final store = StationStore(request, clock: clock ?? () => _now);
  addTearDown(store.dispose);
  return store;
}

void main() {
  group('IV-3A METAR demand and provider backoff', () {
    test('200 targets: count only attempted stations after the first 429',
        () async {
      final ids = List.generate(200, (i) =>
          'KA${String.fromCharCode(65 + i ~/ 26)}${String.fromCharCode(65 + i % 26)}');
      final sent = <String>{};
      var calls = 0;
      final store = _store((uri) async {
        calls++;
        sent.addAll(uri.queryParameters['ids']!.split(','));
        return http.Response('', 429, headers: {'retry-after': '60'});
      });
      final batches = await store.refresh(ids);
      expect(store.busy, isFalse);
      expect([calls, sent.length], [1, 50]);
      expect([batches, ids.where(store.attempted).length,
        ids.where(store.failed).length], [1, 50, 50],
          reason: 'The other 150 stations never left the phone.');
      expect(ids.where(store.attempted).toSet(), sent);
      expect(ids.where(store.failed).toSet(), sent);
      expect(ids.where(store.deferred).length, 150);
      expect(store.warning(ids), 'Failed stations: 50 • Deferred stations: 150');
    });

    for (final hint in ['60', 'Thu, 31 Dec 2026 12:01:00 GMT']) {
      test('Retry-After $hint survives a pan and manual refresh until expiry',
          () async {
        var now = _now;
        var calls = 0;
        final store = _store((_) async {
          calls++;
          if (calls == 1) {
            return http.Response('', 429, headers: {'retry-after': hint});
          }
          return http.Response('', 204);
        }, clock: () => now);
        await store.refresh(['KAAA']);
        now = _now.add(const Duration(seconds: 59));
        await store.refresh(['KBBB']);
        await store.refresh(['KAAA'], force: true);
        expect(calls, 1, reason: 'Both callers share the provider cooldown.');
        expect(store.attempted('KBBB'), isFalse);
        expect(store.failed('KAAA'), isTrue);
        now = _now.add(const Duration(seconds: 60));
        await store.refresh(['KAAA'], force: true);
        expect(calls, 2);
        expect(store.failed('KAAA'), isFalse);
        expect(store.busy, isFalse);
      });
    }

    test('manual refresh shares an identical pending METAR request', () async {
      final gate = Completer<http.Response>();
      var calls = 0;
      final store = _store((_) {
        calls++;
        return gate.future;
      });
      final map = store.refresh(['KAAA']);
      final manual = store.refresh(['KAAA'], force: true);
      gate.complete(_json([_row('KAAA', 5)]));
      await Future.wait([map, manual]);
      expect(store.busy, isFalse);
      expect(store['KAAA']!.obsTime, _now.subtract(const Duration(minutes: 5)));
      expect(calls, 1);
    });

    test('a pan cannot bypass a pending batch and its subsequent cooldown',
        () async {
      final first = Completer<http.Response>();
      var calls = 0;
      final store = _store((_) {
        calls++;
        return calls == 1 ? first.future : Future.value(http.Response('', 204));
      });
      final initial = store.refresh(['KAAA']);
      final pan = store.refresh(['KBBB']);
      first.complete(http.Response('', 429, headers: {'retry-after': '60'}));
      await Future.wait([initial, pan]);
      expect(store.busy, isFalse);
      expect(calls, 1);
      expect(store.attempted('KBBB'), isFalse);
    });
  });

  group('IV-3B shared queue and recovery', () {
    test('overlap shares one failure and retains the other stations', () async {
      final first = Completer<http.Response>();
      final sent = <String>[];
      final store = StationStore((uri) {
        sent.add(uri.queryParameters['ids']!);
        return sent.length == 1
            ? first.future : Future.value(_json([_row('KCCC', 2)]));
      }, wait: (_) async {}, clock: () => _now);
      addTearDown(store.dispose);
      final map = store.refresh(['KAAA', 'KBBB']);
      final manual = store.refresh(['KAAA', 'KBBB', 'KCCC'], force: true);
      expect(sent, ['KAAA,KBBB']);
      first.complete(http.Response('', 400));
      expect(await Future.wait([map, manual]), [1, 1]);
      expect(sent, ['KAAA,KBBB', 'KCCC']);
      expect(store.failed('KAAA'), isTrue);
      expect(store['KCCC']!.freshnessAt(_now), WxFreshness.current);
      expect(store.busy, isFalse);
    });

    test('pan drops obsolete queued IDs but keeps joined and priority work',
        () async {
      final first = Completer<http.Response>();
      final sent = <String>[];
      final waits = <Duration>[];
      final store = StationStore((uri) {
        sent.add(uri.queryParameters['ids']!);
        return sent.length == 1 ? first.future : Future.value(http.Response('', 204));
      }, wait: (d) async { waits.add(d); }, clock: () => _now);
      addTearDown(store.dispose);
      final a = store.refresh(['KAAA'], viewport: true);
      final b = store.refresh(['KBBB', 'KCCC'], viewport: true);
      final joined = store.refresh(['KCCC'], force: true);
      final c = store.refresh(['KDDD', 'KEEE'], viewport: true, priority: ['KEEE']);
      first.complete(http.Response('', 204));
      await Future.wait([a, b, joined, c]);
      expect(sent, ['KAAA', 'KEEE,KCCC,KDDD']);
      expect(waits, [const Duration(seconds: 1)]);
      expect(store.attempted('KBBB'), isFalse);
      expect(store.attempted('KCCC'), isTrue);
      expect(store.busy, isFalse);
    });

    test('provider delay survives pause, preserves timestamps and expires',
        () async {
      var now = _now;
      final replies = [
        _json([_row('KAAA', 5)]),
        http.Response('', 503, headers: {'retry-after': '120'}),
        _json([_row('KAAA', 0)]),
      ];
      final store = StationStore((_) async => replies.removeAt(0),
          clock: () => now, wait: (_) async {});
      addTearDown(store.dispose);
      await store.refresh(['KAAA']);
      final observed = store['KAAA']!.obsTime;
      await store.refresh(['KBBB']);
      store.pause(true);
      store.pause(false);
      await store.refresh(['KAAA'], force: true);
      expect(store.deferred('KAAA'), isTrue);
      expect(store.failed('KAAA'), isFalse);
      expect(store['KAAA']!.isCached, isTrue);
      expect(store['KAAA']!.obsTime, observed);
      expect(replies.length, 1);
      now = now.add(const Duration(minutes: 2));
      await store.refresh(['KAAA']);
      expect(store.warning(['KAAA']), isNull);
      expect(store['KAAA']!.isCached, isFalse);
      expect(store['KAAA']!.obsTime, _now);
      expect(replies, isEmpty);
    });

    test('malformed Retry-After defers later work without a retry storm',
        () async {
      var calls = 0;
      final store = _store((_) async {
        calls++;
        return http.Response('', 429, headers: {'retry-after': 'invalid'});
      });
      await store.refresh(['KAAA']);
      await store.refresh(['KBBB'], force: true);
      expect(calls, 1);
      expect(store.missing('KBBB'), 'METAR refresh deferred');
      expect(store.attempted('KBBB'), isFalse);
    });

    test('a pause during backoff suppresses the retry and stale writes',
        () async {
      var calls = 0;
      final waiting = Completer<void>();
      final release = Completer<void>();
      final store = StationStore((_) async {
        calls++;
        return http.Response('', 429, headers: {'retry-after': '4'});
      }, wait: (d) {
        waiting.complete();
        return release.future;
      });
      addTearDown(store.dispose);
      final pending = store.refresh(['KAAA']);
      await waiting.future;
      store.pause(true);
      release.complete();
      await pending;
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      expect(store.attempted('KAAA'), isFalse);
      expect(store.busy, isFalse);
    });
  });

  group('IV-3A report integrity controls', () {
    test('malformed batch retains the original observation and its age', () async {
      final replies = [
        _json([_row('KAAA', 89)]),
        _json([_row('KAAA', 1), {'rawOb': 'missing identifier'}]),
      ];
      final store = _store((_) async => replies.removeAt(0));
      await store.refresh(['KAAA']);
      final before = store['KAAA']!;
      expect(await store.refresh(['KAAA'], force: true), 1);
      final after = store['KAAA']!;
      expect(after.obsTime, before.obsTime);
      expect(after.freshnessAt(_now), WxFreshness.cached);
      expect(after.freshnessAt(_now.add(const Duration(minutes: 2))),
          WxFreshness.stale);
    });

    test('a 204 removes only the queried station without marking failure',
        () async {
      final replies = [_json([_row('KAAA', 2), _row('KBBB', 3)]),
        http.Response('', 204)];
      final store = _store((_) async => replies.removeAt(0));
      await store.refresh(['KAAA', 'KBBB']);
      await store.refresh(['KAAA'], force: true);
      expect(store['KAAA'], isNull);
      expect(store.attempted('KAAA'), isTrue);
      expect(store.failed('KAAA'), isFalse);
      expect(store['KBBB']!.freshnessAt(_now), WxFreshness.current);
    });

    test('late pre-pause response cannot overwrite resumed observation',
        () async {
      final old = Completer<http.Response>();
      var calls = 0;
      final store = _store((_) => ++calls == 1
          ? old.future : Future.value(_json([_row('KAAA', 1)])));
      final pending = store.refresh(['KAAA']);
      store.pause(true);
      await store.refresh(['KAAA'], force: true);
      expect(calls, 1);
      store.pause(false);
      final resumed = store.refresh(['KAAA']);
      old.complete(http.Response('', 204));
      await Future.wait([pending, resumed]);
      expect(store['KAAA']!.freshnessAt(_now), WxFreshness.current);
      expect(store.busy, isFalse);
    });

    test('timeout and 503 retries leave another successful batch intact',
        () async {
      final calls = <String>[];
      final result = await refreshMetars(
        stationIds: ['KAAA', 'KBBB', 'KCCC'], previous: const {},
        batchSize: 1, wait: (_) async {},
        request: (uri) async {
          final id = uri.queryParameters['ids']!;
          calls.add(id);
          if (id == 'KBBB') throw TimeoutException('simulated timeout');
          if (id == 'KCCC') return http.Response('', 503);
          return _json([_row('KAAA', 3)]);
        },
      );
      expect(calls, ['KAAA', 'KBBB', 'KBBB', 'KCCC', 'KCCC']);
      expect(result.failedBatches, 2);
      expect(result.reports.keys, ['KAAA']);
      expect(result.reports['KAAA']!.freshnessAt(_now), WxFreshness.current);
    });

    test('duplicate observations choose newest and ignore unrelated stations',
        () async {
      final store = _store((_) async =>
          _json([_row('KAAA', 4), _row('KBBB', 0), _row('KAAA', 60)]));
      await store.refresh(['KAAA']);
      expect(store['KAAA']!.obsTime, _now.subtract(const Duration(minutes: 4)));
      expect(store['KBBB'], isNull);
    });

    test('conflicting TAF amendments retain cached forecast through expiry',
        () async {
      final previous = TerminalForecast('KAAA', 'SYNTHETIC', _now, _now,
          _now.add(const Duration(hours: 1)));
      final result = await fetchTafs(['KAAA'], {'KAAA': previous}, (_) async =>
          _json([for (final label in ['FEW040', 'BKN020']) {
            'icaoId': 'KAAA', 'rawTAF': 'TAF AMD KAAA 311200Z 3112/3113 27010KT P6SM $label',
            'issueTime': _now.toIso8601String(),
            'validTimeFrom': _now.toIso8601String(),
            'validTimeTo': previous.until!.toIso8601String(),
          }]), clock: () => _now);
      expect(result.failed, isTrue);
      final cached = result.reports['KAAA']!;
      expect(cached.cached, isTrue);
      expect(cached.raw, previous.raw);
      expect(cached.statusAt(previous.until!), TafStatus.expired);
    });
  });
}
