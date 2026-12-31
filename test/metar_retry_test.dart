import 'dart:convert';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/services/metar_service.dart';
import 'package:http/http.dart' as http;
import 'support/metar_fixture.dart';

void main() {
  test('two transient failures recover without reloading successful batches', () async {
    final calls = <String>[];
    final delays = <Duration>[];
    final result = await refreshMetars(
      stationIds: ['KATL', 'KCLT', 'KGSO'], batchSize: 1, previous: {},
      wait: (d) async { delays.add(d); },
      request: (uri) async {
        final id = uri.queryParameters['ids']!;
        calls.add(id);
        if (calls.length == 2) throw TimeoutException('timeout');
        if (calls.length == 4) return http.Response('', 503);
        return http.Response(jsonEncode([fixtureMetar(id, DateTime.utc(2025))]), 200);
      },
    );
    expect(calls, ['KATL', 'KCLT', 'KCLT', 'KGSO', 'KGSO']);
    expect(delays.map((d) => d.inSeconds), [1, 2]);
    expect(result.reports.length, 3);
    expect(result.failedBatches, 0);
    expect(result.totalBatches, 3);
  });

  test('outage retries are capped and permanent errors are skipped', () async {
    var calls = 0;
    final result = await refreshMetars(
      stationIds: ['KATL', 'KCLT', 'KGSO', 'KJFK'], batchSize: 1, previous: {},
      wait: (_) async {},
      request: (uri) async {
        calls++;
        if (uri.queryParameters['ids'] == 'KATL') return http.Response('', 400);
        throw http.ClientException('offline');
      },
    );
    expect(calls, 6);
    expect(result.failedBatches, 4);
  });

  test('respect short Retry-After and stop requesting on long cooldown', () async {
    var calls = 0;
    final result = await refreshMetars(
      stationIds: ['KATL', 'KCLT'], batchSize: 1, previous: {},
      wait: (d) async { expect(d.inSeconds, 4); },
      request: (_) async => http.Response('', 429,
          headers: {'retry-after': ++calls == 1 ? '4' : '60'}),
    );
    expect(calls, 2);
    expect(result.failedBatches, 1);
    expect(result.totalBatches, 1);
    expect(result.deferred, {'KCLT'});
  });
}
