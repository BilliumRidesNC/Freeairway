import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/database_currency.dart';
import 'package:freeairway/models/station_weather.dart';
import 'package:freeairway/services/metar_service.dart';

void main() {
  final now = DateTime.utc(2026, 12, 29, 12);
  const broken = {'cover': 'BKN', 'base': 4000};
  StationWeather report(List<Object?> layers) => parseMetar('KHBI', {
        'obsTime': now.toIso8601String(),
        'icaoId': 'KHBI',
        'rawOb': 'METAR KHBI 291200Z 27012KT 10SM FEW025${layers.contains(broken) ? " BKN040" : ""} 02/M01 A2992',
        'clouds': layers,
      });
  const few = {'cover': 'FEW', 'base': 2500};

  test('incomplete layers cannot establish absence of a ceiling', () {
    for (final bad in [null, {}, {'cover': '???', 'base': 500}]) {
      expect(report([few, bad]).ceiling, isNot(startsWith('None')),
          reason: 'Unresolved layer $bad');
    }
  });

  test('unresolved cover cannot rule out a lower ceiling', () {
    expect(report([{'base': 600}, broken]).ceiling,
        isNot(equals('BKN 4000 ft')));
  });

  test('complete layers preserve ceiling and non-ceiling reports', () {
    expect(report([few, broken]).ceiling, 'BKN 4000 ft');
    expect(report([few]).ceiling, 'None (FEW 2500)');
  });

  test('cache serialization preserves observation age across cutoff', () {
    final cached = StationWeather.fromJson(report([few]).asCached().toJson());
    final cutoff = now.add(const Duration(minutes: 90));
    expect(cached.freshnessAt(cutoff), WxFreshness.cached);
    expect(cached.freshnessAt(cutoff.add(const Duration(milliseconds: 1))),
        WxFreshness.stale);
  });

  test('waypoint cutoff is identical for offset and UTC clocks', () {
    const cycle = '2026-12-24';
    final cutoff = DateTime.parse('2027-01-20T19:00:00-05:00');
    expect(databaseCurrency(cycle, cutoff.subtract(const Duration(seconds: 1))),
        DatabaseCurrency.withinCycle);
    expect(databaseCurrency(cycle, cutoff), DatabaseCurrency.expired);
  });
}
