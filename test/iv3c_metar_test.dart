// Synthetic observations. Threshold references and limitations in docs/iv3c-metar.md.
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/station_weather.dart';
import 'package:freeairway/services/metar_service.dart';
import 'package:freeairway/services/station_store.dart';
import 'package:http/http.dart' as http;

final _now = DateTime.utc(2026, 12, 31, 12);

Map<String, dynamic> _row({String id = 'KAAA', String wind = '27012G20KT',
    String vis = '10SM', String sky = 'CLR', String category = 'VFR'}) => {
  'icaoId': id, 'obsTime': _now.millisecondsSinceEpoch ~/ 1000,
  'rawOb': 'METAR $id 311200Z $wind $vis $sky 02/M01 A2992 RMK AO2',
  'fltCat': category, 'wdir': 270, 'wspd': 12, 'wgst': 20,
  'visib': '10+', 'clouds': [{'cover': 'CLR'}], 'altim': 1013.2,
};

StationWeather _parse(Map<String, dynamic> row) => parseMetar('KAAA', row);

void main() {
  test('AWC field shape, raw text, wind, visibility and altimeter', () {
    final row = _row();
    final wx = _parse(row);
    expect(wx.rawOb, row['rawOb']);
    expect(wx.obsTime, _now);
    expect(wx.wind, '270° at 12G20 kt');
    expect(wx.altimeter, '29.92 inHg');
    expect(wx.visibility, '10+ SM');
    expect(wx.fltCat, 'VFR');
    expect(wx.ceiling, 'None (CLR)');
  });

  test('the observation time takes priority over receipt and nominal report time', () {
    // Synthetic station with the field shapes of a US AWC JSON observation.
    final wx = parseMetar('KAAA', {
      'icaoId': 'KAAA', 'obsTime': 1798725180,
      'receiptTime': '2026-12-31T13:56:39.558Z',
      'reportTime': '2026-12-31T14:00:00.000Z',
      'rawOb': 'METAR KAAA 311353Z 17012KT 10SM OVC220 02/M01 A2999 RMK AO2',
      'wdir': 170, 'wspd': 12, 'visib': '10+', 'altim': 1015.7,
      'clouds': [{'cover': 'OVC', 'base': 22000}], 'fltCat': 'VFR',
    });
    expect(wx.obsTime, DateTime.utc(2026, 12, 31, 13, 53));
    expect(wx.wind, '170° at 12 kt');
    expect(wx.ceiling, 'OVC 22000 ft');
    expect(wx.altimeter, '29.99 inHg');
    expect(wx.fltCat, 'VFR');
    expect(wx.freshnessAt(DateTime.utc(2026, 12, 31, 15, 24)), WxFreshness.stale);
  });

  test('flight category edges use the more restrictive component', () {
    for (final (base, vis, category) in [
      (400, 10, 'LIFR'), (500, 10, 'IFR'), (900, 10, 'IFR'),
      (1000, 10, 'MVFR'), (3000, 10, 'MVFR'), (3100, 10, 'VFR'),
      (4000, 1, 'IFR'), (4000, 2, 'IFR'), (4000, 3, 'MVFR'),
      (4000, 5, 'MVFR'), (4000, 6, 'VFR'), (500, 3, 'IFR'),
      (1000, 1, 'IFR'), (400, 3, 'LIFR'),
    ]) {
      final sky = 'BKN${(base ~/ 100).toString().padLeft(3, '0')}';
      final row = _row(sky: sky, vis: '${vis}SM', category: category)
        ..['clouds'] = [{'cover': 'BKN', 'base': base}]
        ..['visib'] = vis;
      expect(_parse(row).fltCat, category, reason: '$sky $vis SM');
      row['fltCat'] = category == 'VFR' ? 'IFR' : 'VFR';
      expect(_parse(row).fltCat, isNull, reason: 'conflict $sky $vis SM');
    }
  });

  test('raw and decoded visibility conflicts cannot present VFR', () {
    expect(_parse(_row(vis: '1/2SM')).fltCat, isNull);
    final row = _row(vis: '1 1/2SM', category: 'IFR')..['visib'] = '1.5';
    expect(_parse(row).fltCat, 'IFR');
    expect(_parse(row).visibility, '1.5 SM');
    final low = _row(vis: 'M1/4SM', category: 'LIFR')..['visib'] = 0.25;
    expect(_parse(low).visibility, '<0.25 SM');
    expect(_parse(low).fltCat, 'LIFR');
    for (final value in [null, -1, 'unknown', '1/0', '3 SM', double.infinity]) {
      final wx = _parse(_row()..['visib'] = value);
      expect(wx.visibility, isNull);
      expect(wx.fltCat, isNull);
    }
  });

  test('metric-only or ambiguous visibility stays unavailable', () {
    for (final vis in ['9999', 'CAVOK', '1/0SM', '10SM 1/2SM']) {
      final wx = _parse(_row(vis: vis));
      expect(wx.visibility, isNull, reason: vis);
      expect(wx.fltCat, isNull, reason: vis);
      expect(wx.rawOb, contains(vis));
    }
  });

  test('vertical visibility may be separate and obscured heights stay unknown', () {
    final row = _row(sky: 'VV004', category: 'LIFR')
      ..['clouds'] = []
      ..['vertVis'] = 400;
    expect(_parse(row).ceiling, 'VV 400 ft');
    expect(_parse(row).fltCat, 'LIFR');
    final unknown = _row(sky: 'VV///')
      ..['clouds'] = [{'cover': 'VV', 'base': null}];
    expect(_parse(unknown).fltCat, isNull);
    expect(_parse(unknown).ceiling, 'Unknown ceiling base');
  });

  test('bad layers and omitted low ceilings suppress category', () {
    for (final base in [null, -100, 100.5, '500', double.infinity]) {
      final row = _row(sky: 'BKN005 OVC040')..['clouds'] = [
        {'cover': 'OVC', 'base': 4000}, {'cover': 'BKN', 'base': base},
      ];
      expect(_parse(row).fltCat, isNull);
      expect(_parse(row).ceiling, 'Unknown ceiling base');
    }
    expect(_parse(_row(sky: 'OVC003')).fltCat, isNull);
    expect(_parse(_row()..['fltCat'] = 'INVALID').fltCat, isNull);
    expect(_parse(_row()..remove('fltCat')).fltCat, isNull);
  });

  test('calm, variable and invalid winds retain their meaning', () {
    final calm = _row(wind: '00000KT')..['wdir'] = 0..['wspd'] = 0..remove('wgst');
    expect(_parse(calm).wind, 'Calm');
    final variable = _row(wind: 'VRB03KT')
      ..['wdir'] = 'VRB'..['wspd'] = 3..remove('wgst');
    expect(_parse(variable).wind, 'VRB at 3 kt');
    for (final (field, value) in [('wdir', 361), ('wspd', -2), ('wgst', 8),
        ('wspd', 14), ('wdir', 'oops'), ('wgst', double.infinity)]) {
      expect(_parse(_row()..[field] = value).wind, isNull);
    }
  });

  test('wrong units and conflicting altimeter settings are withheld', () {
    for (final pressure in [29.92, 0, -5, 999.0, double.nan]) {
      expect(_parse(_row()..['altim'] = pressure).altimeter, isNull);
    }
    final row = _row()..['altim'] = 1015.7;
    row['rawOb'] = 'SPECI KAAA 311200Z 27012G20KT 10SM CLR 02/M01 A2999';
    expect(_parse(row).altimeter, '29.99 inHg');
  });

  test('raw identity, missing reports and time disagreements are rejected', () {
    for (final raw in ['METAR KBBB 311200Z 27012KT 10SM CLR',
        'KAAA 311201Z 27012KT 10SM CLR', 'KAAA 311200Z NIL', '', 'junk']) {
      expect(() => _parse(_row()..['rawOb'] = raw), throwsFormatException);
    }
    for (final time in [null, '2026-12-31T12:00:00', '2026-11-61T12:00:00Z',
        '2026-12-30T36:00:00Z', 1798718400000, double.infinity]) {
      expect(() => _parse(_row()..['obsTime'] = time), throwsFormatException);
    }
  });

  test('UTC offsets, cached age and clock tolerance at exact limits', () {
    final wx = _parse(_row()..['obsTime'] = '2026-12-31T07:00:00-05:00');
    expect(wx.obsTime, _now);
    expect(wx.obsLabel, '1200Z');
    final early = _now.subtract(const Duration(minutes: 5));
    final late = _now.add(const Duration(minutes: 90));
    expect(wx.freshnessAt(early), WxFreshness.current);
    expect(wx.freshnessAt(early.subtract(const Duration(milliseconds: 1))), WxFreshness.stale);
    final cached = StationWeather.fromJson(wx.asCached().toJson());
    expect(cached.freshnessAt(late), WxFreshness.cached);
    expect(cached.freshnessAt(late.add(const Duration(milliseconds: 1))), WxFreshness.stale);
  });

  test('same-time contradictions never select an arbitrary winner', () async {
    final a = _row();
    final b = _row(sky: 'OVC004', category: 'LIFR')
      ..['clouds'] = [{'cover': 'OVC', 'base': 400}];
    for (final rows in [[a, b], [b, a]]) {
      final store = StationStore((_) async => http.Response(jsonEncode(rows), 200),
          clock: () => _now);
      addTearDown(store.dispose);
      await store.refresh(['KAAA']);
      expect(store['KAAA'], isNull);
      expect(store.failed('KAAA'), isTrue);
    }
  });

  test('a bad station cannot displace cache or poison a valid neighbor', () async {
    final replies = [
      [_row()],
      [_row()..['rawOb'] = 'METAR KBBB 311200Z NIL', _row(id: 'KBBB')],
    ];
    final store = StationStore((_) async => http.Response(jsonEncode(replies.removeAt(0)), 200),
        wait: (_) async {}, clock: () => _now);
    addTearDown(store.dispose);
    await store.refresh(['KAAA']);
    await store.refresh(['KAAA', 'KBBB'], force: true);
    expect(store['KAAA']!.freshnessAt(_now), WxFreshness.cached);
    expect(store['KAAA']!.obsTime, _now);
    expect(store.failed('KAAA'), isTrue);
    expect(store['KBBB']!.freshnessAt(_now), WxFreshness.current);
  });

  test('identical duplicates and older conflicts do not hide the newest report', () async {
    final older = _row()..['obsTime'] = '2026-12-31T11:59:00Z'
      ..['rawOb'] = 'METAR KAAA 311159Z 27012G20KT 10SM CLR 02/M01 A2992';
    final conflict = {...older, 'rawOb': '${older["rawOb"]} RMK AO2'};
    for (final rows in [[older, conflict, _row(), _row()], [_row(), conflict, older]]) {
      final store = StationStore((_) async => http.Response(jsonEncode(rows), 200),
          clock: () => _now);
      addTearDown(store.dispose);
      expect(await store.refresh(['KAAA']), 0);
      expect(store['KAAA']!.obsTime, _now);
      expect(store['KAAA']!.fltCat, 'VFR');
    }
  });

  test('future observation cannot replace cache, explicit correction can', () async {
    final later = _row()..['obsTime'] = '2026-12-31T12:06:00Z'
      ..['rawOb'] = 'METAR KAAA 311206Z 27012G20KT 10SM CLR 02/M01 A2992';
    final correction = _row(sky: 'BKN008', category: 'IFR')
      ..['clouds'] = [{'cover': 'BKN', 'base': 800}]
      ..['rawOb'] = 'METAR KAAA 311200Z COR 27012G20KT 10SM BKN008 02/M01 A2992';
    final rows = [_row(), later, correction, _row()];
    final store = StationStore((_) async => http.Response(jsonEncode([rows.removeAt(0)]), 200),
        wait: (_) async {}, clock: () => _now);
    addTearDown(store.dispose);
    await store.refresh(['KAAA']);
    expect(await store.refresh(['KAAA'], force: true), 1);
    expect(store['KAAA']!.isCached, isTrue);
    expect(store['KAAA']!.obsTime, _now);
    expect(await store.refresh(['KAAA'], force: true), 0);
    expect(store['KAAA']!.fltCat, 'IFR');
    expect(await store.refresh(['KAAA'], force: true), 1);
    expect(store['KAAA']!.isCached, isTrue);
    expect(store['KAAA']!.fltCat, 'IFR');
  });

  test('remarks do not override the observation or invent a lower ceiling', () {
    final row = _row()..['rawOb'] = 'SPECI KAAA 311200Z AUTO 27012G20KT '
        '10SM FEW005 SCT010 02/M01 Q1013 RMK VIS 1/2SM OVC003 A2750'
      ..['clouds'] = [{'cover': 'FEW', 'base': 500}, {'cover': 'SCT', 'base': 1000}];
    final wx = _parse(row);
    expect(wx.visibility, '10+ SM');
    expect(wx.ceiling, startsWith('None'));
    expect(wx.fltCat, 'VFR');
    expect(wx.altimeter, '29.92 inHg');
  });
}
