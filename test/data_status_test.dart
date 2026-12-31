import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:freeairway/models/database_currency.dart';
import 'package:freeairway/models/station_weather.dart';
import 'package:freeairway/services/metar_service.dart';
import 'support/metar_fixture.dart';

final clock = DateTime.utc(2026, 12, 21, 12);
StationWeather wx(String id, {Duration age = Duration.zero}) => StationWeather(
  stationId: id, fltCat: 'VFR', rawOb: 'SYNTHETIC TEST METAR',
  obsTime: clock.subtract(age),
);

Map<String, dynamic> report(String id, DateTime time) => {
  ...fixtureMetar(id, time),
  'obsTime': time.millisecondsSinceEpoch ~/ 1000,
};

void main() {
  group('date-based NASR currency', () {
    test('within window, expires on next calendar cycle date', () {
      expect(databaseCurrency('2026-11-26', clock), DatabaseCurrency.withinCycle);
      expect(databaseCurrency('2026-11-26', DateTime.utc(2026,12,24)),
          DatabaseCurrency.expired);
    });
    test('future and effective-day data are not labeled current', () {
      expect(databaseCurrency('2026-12-24', clock), DatabaseCurrency.preview);
      expect(databaseCurrency('2026-12-24', DateTime.utc(2026,12,24,12)),
          DatabaseCurrency.transition);
    });
    test('invalid or missing dates cannot be labeled current', () {
      for (final date in [null, '2026-02-30', 'unknown', '2026-1-1']) {
        expect(databaseCurrency(date, clock), DatabaseCurrency.unknown);
      }
    });
  });

  group('weather status', () {
    test('valid report becomes stale at exact age boundary', () {
      expect(wx('KAAA', age: const Duration(minutes: 90)).freshnessAt(clock),
          WxFreshness.current);
      expect(wx('KAAA', age: const Duration(minutes: 90, seconds: 1)).freshnessAt(clock),
          WxFreshness.stale);
    });
    test('cached, demo and missing raw reports are distinct', () {
      expect(wx('KAAA').asCached().freshnessAt(clock), WxFreshness.cached);
      expect(const StationWeather(stationId: 'KAAA', isDemo: true).freshnessAt(clock),
          WxFreshness.demo);
      expect(StationWeather(stationId: 'KAAA', obsTime: clock).freshnessAt(clock),
          WxFreshness.unavailable);
      expect(StationWeather.fromJson(wx('KAAA').asCached().toJson()).freshnessAt(clock),
          WxFreshness.cached);
    });
    test('a future timestamp outside clock-skew tolerance is stale', () {
      expect(wx('KAAA', age: const Duration(minutes: -6)).freshnessAt(clock),
          WxFreshness.stale);
    });
  });

  group('METAR refresh', () {
    test('a later failed batch preserves earlier success and marks cache', () async {
      final result = await refreshMetars(
        cooldown: MetarCooldown(() => clock),
        stationIds: ['KAAA','KBBB'], batchSize: 1,
        previous: {'KAAA': wx('KAAA', age: const Duration(minutes: 10)), 'KBBB': wx('KBBB')},
        request: (uri) async {
          if (uri.queryParameters['ids'] == 'KAAA') {
            return http.Response(jsonEncode([report('KAAA', clock)]), 200);
          }
          throw TimeoutException('test timeout');
        },
      );
      expect(result.failedBatches, 1);
      expect(result.totalBatches, 2);
      expect(result.reports['KAAA']!.obsTime, clock);
      expect(result.reports['KAAA']!.isCached, isFalse);
      expect(result.reports['KBBB']!.freshnessAt(clock), WxFreshness.cached);
    });
    test('204 and omitted stations in a 200 clear previously cached weather', () async {
      final result = await refreshMetars(
        cooldown: MetarCooldown(() => clock),
        stationIds: ['KAAA','KBBB'], batchSize: 1,
        previous: {'KAAA': wx('KAAA'), 'KBBB': wx('KBBB')},
        request: (uri) async => uri.queryParameters['ids'] == 'KAAA'
            ? http.Response('', 204) : http.Response('[]', 200),
      );
      expect(result.reports, isEmpty);
      expect(result.failedBatches, 0);
    });
    test('malformed response retains cached observations', () async {
      final result = await refreshMetars(
        cooldown: MetarCooldown(() => clock),
        stationIds: ['KAAA'], previous: {'KAAA': wx('KAAA')},
        request: (_) async => http.Response('{"error":"wrong shape"}', 200),
      );
      expect(result.failedBatches, 1);
      expect(result.reports['KAAA']!.isCached, isTrue);
    });
    test('duplicate reports choose newest observation and ignore unrelated stations', () async {
      final result = await refreshMetars(
        cooldown: MetarCooldown(() => clock),
        stationIds: ['KAAA'], previous: {},
        request: (_) async => http.Response(jsonEncode([
          report('KAAA', clock),
          report('KAAA', clock.subtract(const Duration(minutes: 10))),
          report('KBBB', clock),
        ]), 200),
      );
      expect(result.reports.keys, ['KAAA']);
      expect(result.reports['KAAA']!.obsTime, clock);
    });
    test('lowest ceiling selected even if layers out of order', () {
      final data = report('KAAA', clock)
        ..['rawOb'] = 'METAR KAAA 211200Z 27012KT 10SM BKN012 OVC050 02/M01 A2992'
        ..['fltCat'] = 'MVFR'
        ..['clouds'] = [
          {'cover': 'OVC', 'base': 5000},
          {'cover': 'BKN', 'base': 1200},
        ];
      expect(parseMetar('KAAA', data).ceiling, 'BKN 1200 ft');
    });
  });
}
