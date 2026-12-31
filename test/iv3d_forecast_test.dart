// Ground validation only. All provider responses are synthetic.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/services/aloft_service.dart';
import 'package:freeairway/services/flight_weather_service.dart';
import 'package:http/http.dart' as http;

final start = DateTime.utc(2027);
final issued = DateTime.utc(2026, 12, 31, 23, 30);
final end = start.add(const Duration(hours: 30));

Map<String, dynamic> taf({String id = 'KAAA', int minute = 30,
    String prefix = 'TAF', String body = '0100/0206 25012KT P6SM SKC'}) => {
  'icaoId': id,
  'issueTime': DateTime.utc(2026, 12, 31, 23, minute).toIso8601String(),
  'validTimeFrom': start.millisecondsSinceEpoch ~/ 1000,
  'validTimeTo': end.millisecondsSinceEpoch ~/ 1000,
  'rawTAF': '$prefix $id 3123${minute}Z $body',
};

Future<TafResult> readTafs(List<Object> rows, [TerminalForecast? old]) =>
    fetchTafs(['KAAA', 'KBBB'], {if (old != null) 'KAAA': old},
        (_) async => http.Response(jsonEncode(rows), 200), clock: () => start);

Map<String, dynamic> grid([List<String> times = const ['2027-01-01T00:00']]) {
  final units = {'time': 'iso8601'};
  final hourly = <String, dynamic>{'time': times};
  for (final p in levels) {
    void add(String field, String unit, double value) {
      final key = '${field}_${p}hPa';
      units[key] = unit;
      hourly[key] = List<double?>.filled(times.length, value);
    }
    add('geopotential_height', 'm', {925: 762.0, 850: 1524.0, 700: 3048.0, 600: 4267.2}[p]!);
    add('wind_speed', 'km/h', 37.04);
    add('wind_direction', '°', 270);
    add('temperature', '°C', -8.5);
  }
  return {'hourly': hourly, 'hourly_units': units, 'utc_offset_seconds': 0,
    'latitude': 36.0, 'longitude': -80.0, 'elevation': 240};
}

Profile parse(Map<String, dynamic> data) => parseAloft(data, start, 36, -80);

void main() {
  test('30 hour TAF spans year end with an exclusive expiry', () {
    final t = TerminalForecast.fromJson(taf());
    expect(t.statusAt(issued), TafStatus.notYetValid);
    expect(t.statusAt(start), TafStatus.validWindow);
    expect(t.statusAt(end.subtract(const Duration(milliseconds: 1))), TafStatus.validWindow);
    expect(t.asCached().statusAt(end), TafStatus.expired);
    expect(t.statusAt(issued.subtract(const Duration(minutes: 5))), TafStatus.notYetValid);
    expect(t.statusAt(issued.subtract(const Duration(minutes: 5, seconds: 1))), TafStatus.unknown);
  });

  test('raw identity, issue stamp and validity must agree with structured fields', () async {
    for (final row in [
      taf(id: 'KBBB')..['icaoId'] = 'KAAA',
      taf()..['issueTime'] = '2026-12-31T23:31:00Z',
      taf()..['issueTime'] = '2026-11-61T23:30:00Z',
      taf()..['validTimeTo'] = '2027-01-02T07:00:00Z',
      taf()..remove('validTimeFrom'),
      taf(body: '0100/0300 18012KT P6SM SKC')..['validTimeTo'] = '2027-01-03T00:00:00Z',
      taf()..['rawTAF'] = 'not a forecast',
    ]) {
      final result = await readTafs([row]);
      expect(result.failed, isTrue, reason: row.toString());
      expect(result.reports, isEmpty);
    }
  });

  test('a provider rollback cannot resurrect weather after cancellation', () async {
    final old = TerminalForecast.fromJson(taf(prefix: 'TAF AMD', minute: 45, body: '0100/0206 CNL'));
    final res = await readTafs([taf()], old);
    expect(res.reports['KAAA']!.statusAt(start), TafStatus.cancelled);
    expect(res.reports['KAAA']!.cached, isTrue);
    expect(res.failed, isTrue);
  });

  test('NIL with no period supersedes the prior report', () async {
    final nil = taf(minute: 45, body: 'NIL=')..remove('validTimeFrom')..remove('validTimeTo');
    final res = await readTafs([nil], TerminalForecast.fromJson(taf()));
    expect(res.failed, isFalse);
    expect(res.reports['KAAA']!.statusAt(start), TafStatus.cancelled);
    expect(res.reports['KAAA']!.cached, isFalse);
  });

  test('latest amendment wins even if older versions conflict', () async {
    final a = taf(), b = taf(body: '0100/0206 09004KT P6SM SCT020');
    final newest = taf(prefix: 'TAF AMD', minute: 45);
    for (final rows in [[a,b,newest], [newest,b,a]]) {
      final res = await readTafs(rows);
      expect(res.failed, isFalse);
      expect(res.reports['KAAA']!.raw, newest['rawTAF']);
    }
  });

  test('equal issue conflicts preserve cache without dropping neighboring TAF', () async {
    final old = TerminalForecast.fromJson(taf());
    final a = taf(minute: 45), b = taf(minute: 45, body: '0100/0206 09004KT P6SM SCT020');
    for (final rows in [[a,b], [b,a]]) {
      final res = await readTafs([...rows, taf(id: 'KBBB')], old);
      expect(res.failed, isTrue);
      expect(res.reports['KAAA']!.cached, isTrue);
      expect(res.reports['KAAA']!.statusAt(end), TafStatus.expired);
      expect(res.reports['KBBB']?.cached, isFalse);
    }
  });

  test('a different unmarked version at the same issue cannot replace cache', () async {
    final old = TerminalForecast.fromJson(taf());
    final res = await readTafs([taf(body: '0100/0206 35012KT P6SM SKC')], old);
    expect(res.failed, isTrue);
    expect(res.reports['KAAA']!.raw, old.raw);
    expect(res.reports['KAAA']!.cached, isTrue);
  });

  test('a withdrawal at the latest issue time wins in either order', () async {
    final active = taf(), cancel = taf(prefix: 'TAF AMD', body: '0100/0206 CNL');
    for (final rows in [[active, cancel], [cancel, active]]) {
      final res = await readTafs(rows, TerminalForecast.fromJson(active));
      expect(res.failed, isFalse);
      expect(res.reports['KAAA']!.statusAt(start), TafStatus.cancelled);
    }
  });

  test('same-time explicit COR supersedes original, but cannot undo withdrawal', () async {
    final old = TerminalForecast.fromJson(taf());
    final corrected = taf(prefix: 'TAF COR', body: '0100/0206 09010KT P6SM BKN020');
    final first = await readTafs([corrected], old);
    expect(first.failed, isFalse);
    expect(first.reports['KAAA']!.revision, 'COR');
    final cancelled = await readTafs([taf(body: '0100/0206 CNL')], first.reports['KAAA']);
    expect(cancelled.reports['KAAA']!.statusAt(start), TafStatus.cancelled);
    final rollback = await readTafs([corrected], cancelled.reports['KAAA']);
    expect(rollback.reports['KAAA']!.statusAt(start), TafStatus.cancelled);
    expect(rollback.failed, isTrue);
  });

  test('24 end hour is next midnight and raw change groups are preserved', () {
    final row = taf(body: '0100/0124 25012KT P6SM SKC\n  FM011200 29016KT P6SM BKN020=')
      ..['validTimeTo'] = '2027-01-02T00:00:00Z'
      ..['issueTime'] = '2026-12-31 18:30:00-05:00';
    final t = TerminalForecast.fromJson(row);
    expect(t.issued, issued);
    expect(t.statusAt(DateTime.utc(2027, 1, 2)), TafStatus.expired);
    expect(t.raw, row['rawTAF']);
  });

  test('future issuance is rejected even for cancellation', () async {
    final row = taf(body: '0100/0206 CNL');
    final r = await fetchTafs(['KAAA'], const {},
        (_) async => http.Response(jsonEncode([row]), 200),
        clock: () => issued.subtract(const Duration(minutes: 6)));
    expect(r.rejected, {'KAAA'});
    expect(r.reports, isEmpty);
  });

  test('partial invalidity is distinct from an authoritative omission', () async {
    final r = await readTafs([taf(id: 'KBBB')..remove('issueTime')],
        TerminalForecast.fromJson(taf()));
    expect(r.rejected, {'KBBB'});
    expect(r.reports, isEmpty);
  });

  test('request specifies one GFS point and all four pressure levels', () {
    final q = forecastUri(36.12345, -80.54321).queryParameters;
    expect(q['models'], 'gfs_global');
    expect(q['timezone'], 'GMT');
    expect(q['wind_speed_unit'], 'kmh');
    expect(q['latitude'], '36.123');
    expect(q['longitude'], '-80.543');
    expect(q['hourly']!.split(','), unorderedEquals([
      for (final p in [925,850,700,600])
        for (final f in ['wind_direction','wind_speed','geopotential_height','temperature'])
          '${f}_${p}hPa'
    ]));
  });

  test('four levels preserve direction, speed, height and temperature', () {
    final rows = parse(grid()).values.single;
    expect(rows.map((r) => r.pressure), [925,850,700,600]);
    expect(rows.map((r) => r.feet), [2500,5000,10000,14000]);
    for (final row in rows) {
      expect(row.knots, closeTo(20, 1e-8));
      expect(row.direction, 270);
      expect(row.celsius, -8.5);
    }
  });

  test('forecast cutoff includes exact UTC hour and twelve hours only', () {
    final times = List.generate(15, (i) => start.add(Duration(hours: i-1))
        .toIso8601String().substring(0,16));
    final result = parse(grid(times));
    expect(result.length, 13);
    expect(result.keys.first, start);
    expect(result.keys.last, start.add(const Duration(hours: 12)));
  });

  test('reject repeated, reversed, non-hour and normalized bad calendar times', () {
    for (final times in [
      ['2027-01-01T00:00','2027-01-01T00:00'],
      ['2027-01-01T01:00','2027-01-01T00:00'],
      ['2027-01-01T00:30'], ['2026-12-32T00:00'], ['2026-12-31T24:00'],
    ]) {
      expect(() => parse(grid(times)), throwsFormatException, reason: times.toString());
    }
  });

  test('time unit, grid bounds and UTC offset must match the request', () {
    for (final data in [
      grid()..['hourly_units']['time'] = 'unixtime',
      grid()..['utc_offset_seconds'] = 3600,
      grid()..['longitude'] = -79.5,
      grid()..['elevation'] = -9999,
      grid()..['hourly'] = null,
    ]) {
      expect(() => parse(data), throwsFormatException);
    }
  });

  test('omit levels at terrain, below it, or missing one measurement', () {
    final data = grid()..['elevation'] = 1524;
    data['hourly']['temperature_700hPa'][0] = null;
    expect(parse(data).values.single.single.pressure, 600);
    data['hourly_units']['wind_speed_600hPa'] = 'mph';
    expect(() => parse(data), throwsFormatException);
  });

  test('inverted pressure heights must not become a plausible profile', () {
    final data = grid();
    data['hourly']['geopotential_height_700hPa'][0] = 1000.0;
    expect(() => parse(data), throwsFormatException);
  });

  test('short fields, nonfinite values and wrong units only omit affected levels', () {
    final data = grid();
    data['hourly']['wind_speed_850hPa'] = [];
    data['hourly']['wind_direction_925hPa'][0] = double.nan;
    data['hourly_units']['temperature_700hPa'] = '°F';
    expect(parse(data).values.single.single.pressure, 600);
  });

  test('nearby grid across date line accepted, remote or nonexistent grid rejected', () {
    final data = grid()..['longitude'] = -179.95;
    expect(parseAloft(data, start, 36, 179.95), isNotEmpty);
    data['longitude'] = 180.1;
    expect(() => parseAloft(data, start, 36, 179.95), throwsFormatException);
  });

  test('reject invalid requested coordinates before contacting provider', () {
    expect(() => forecastUri(91, 0), throwsArgumentError);
    expect(() => forecastUri(36, double.nan), throwsArgumentError);
  });
}
