import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:freeairway/services/flight_weather_service.dart';

void main() {
  final issue = DateTime.utc(2026, 12, 22, 18);
  final from = issue.add(const Duration(hours: 1));
  final until = from.add(const Duration(hours: 24));
  Map<String, dynamic> row({String id = 'KGSO', String raw = 'SKC',
      DateTime? issued}) => {
    'icaoId': id, 'rawTAF': 'TAF $id 2218${issued == null ? "00" : "01"}Z 2219/2319 '
        '${raw == "CNL" ? "CNL" : "27010KT P6SM $raw"}',
    'issueTime': (issued ?? issue).toIso8601String(),
    'validTimeFrom': from.millisecondsSinceEpoch ~/ 1000,
    'validTimeTo': until.millisecondsSinceEpoch ~/ 1000,
  };
  test('TAF validity is explicit and end is exclusive', () {
    final taf = TerminalForecast.fromJson(row());
    expect(taf.statusAt(issue), TafStatus.notYetValid);
    expect(taf.statusAt(from), TafStatus.validWindow);
    expect(taf.statusAt(until), TafStatus.expired);
    expect(taf.statusAt(issue.subtract(const Duration(hours: 1))), TafStatus.unknown);
    expect(() => TerminalForecast.fromJson(row()..remove('validTimeTo')),
        throwsFormatException);
    expect(TerminalForecast('KGSO', taf.raw, issue, from, null).statusAt(from),
        TafStatus.unknown);
    expect(TerminalForecast.fromJson(row(raw: 'CNL')).statusAt(from),
        TafStatus.cancelled);
  });
  test('latest TAF selected, unrelated stations excluded, missing stations cleared', () async {
    final res = await fetchTafs(['KGSO', 'KCLT', '7NC9'],
        {'KCLT': TerminalForecast.fromJson(row(id: 'KCLT'))}, (uri) async {
      expect(uri.path, '/api/data/taf');
      expect(uri.queryParameters['ids'], 'KGSO,KCLT');
      return http.Response(jsonEncode([
        row(raw: 'BKN050', issued: issue.add(const Duration(minutes: 1))),
        row(raw: 'FEW020'), row(id: 'KATL')
      ]), 200);
    }, clock: () => from);
    expect(res.failed, false);
    expect(res.reports.keys, ['KGSO']);
    expect(res.reports['KGSO']!.raw, endsWith('BKN050'));
  });
  test('failed, malformed or ambiguous responses retain only marked cache', () async {
    final previous = {'KGSO': TerminalForecast.fromJson(row())};
    for (final response in [
      http.Response('error', 429),
      http.Response('{}', 200),
      http.Response(jsonEncode([row(raw: 'FEW020'), row(raw: 'OVC040')]), 200)
    ]) {
      final result = await fetchTafs(['KGSO'], previous, (_) async => response, clock: () => from);
      expect(result.failed, true);
      expect(result.reports['KGSO']!.cached, true);
    }
    final empty = await fetchTafs(['KGSO'], previous, (_) async => http.Response('', 204));
    expect(empty.failed, false);
    expect(empty.reports, isEmpty);
  });
  test('station query limited and no query for non-ICAO IDs', () async {
    final result = await fetchTafs(['7NC9'], {}, (_) async => throw StateError('unexpected'));
    expect(result.reports, isEmpty);
    await expectLater(fetchTafs(List.generate(31, (i) => 'KAA' + String.fromCharCode(65 + i % 26))
        .asMap().entries.map((e) => 'K' + String.fromCharCode(65 + e.key ~/ 26) + 'A' + String.fromCharCode(65 + e.key % 26)),
        {}, (_) async => throw StateError('unexpected')), throwsArgumentError);
  });
}
