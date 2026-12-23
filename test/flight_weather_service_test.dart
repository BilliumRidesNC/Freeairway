import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:freeairway/services/flight_weather_service.dart';

void main() {
  final issue = DateTime.utc(2026, 12, 22, 18);
  final from = issue.add(const Duration(hours: 1));
  final until = from.add(const Duration(hours: 24));
  Map<String, dynamic> row({String id = 'KGSO', String raw = 'TEST TAF KGSO',
      DateTime? issued}) => {
    'icaoId': id, 'rawTAF': raw,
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
    expect(TerminalForecast.fromJson(row()..remove('validTimeTo')).statusAt(from),
        TafStatus.unknown);
    expect(TerminalForecast.fromJson(row(raw: 'KGSO CNL')).statusAt(from),
        TafStatus.cancelled);
  });
  test('latest TAF selected, unrelated stations excluded, missing stations cleared', () async {
    final res = await fetchTafs(['KGSO', 'KCLT', '7NC9'],
        {'KCLT': TerminalForecast.fromJson(row(id: 'KCLT'))}, (uri) async {
      expect(uri.path, '/api/data/taf');
      expect(uri.queryParameters['ids'], 'KGSO,KCLT');
      return http.Response(jsonEncode([
        row(raw: 'new', issued: issue.add(const Duration(minutes: 1))),
        row(raw: 'old'), row(id: 'KATL')
      ]), 200);
    });
    expect(res.failed, false);
    expect(res.reports.keys, ['KGSO']);
    expect(res.reports['KGSO']!.raw, 'new');
  });
  test('failed, malformed or ambiguous responses retain only marked cache', () async {
    final previous = {'KGSO': TerminalForecast.fromJson(row())};
    for (final response in [
      http.Response('error', 429),
      http.Response('{}', 200),
      http.Response(jsonEncode([row(raw: 'one'), row(raw: 'two')]), 200)
    ]) {
      final result = await fetchTafs(['KGSO'], previous, (_) async => response);
      expect(result.failed, true);
      expect(result.reports['KGSO']!.cached, true);
    }
    final empty = await fetchTafs(['KGSO'], previous, (_) async => http.Response('', 204));
    expect(empty.failed, false);
    expect(empty.reports, isEmpty);
  });
  test('wind table is raw and selected parameters are exact', () async {
    final result = await fetchWindReference('mia', '06', (uri) async {
      expect(uri.path, '/api/data/windtemp');
      expect(uri.queryParameters, {'region':'mia','level':'low','fcst':'06'});
      return http.Response('VALID 230000Z FOR USE 222100-230600Z\nFT 3000 6000\nGSO 9900 2318+04', 200);
    });
    expect(result.raw, contains('9900'));
    await expectLater(fetchWindReference('bos', '12', (_) async =>
        http.Response('<html>error</html>', 200)), throwsFormatException);
    await expectLater(fetchWindReference('mia', '99', (_) async =>
        http.Response('', 204)), throwsArgumentError);
  });
  test('station query limited and no query for non-ICAO IDs', () async {
    final result = await fetchTafs(['7NC9'], {}, (_) async => throw StateError('unexpected'));
    expect(result.reports, isEmpty);
    await expectLater(fetchTafs(List.generate(31, (i) => 'KAA' + String.fromCharCode(65 + i % 26))
        .asMap().entries.map((e) => 'K' + String.fromCharCode(65 + e.key ~/ 26) + 'A' + String.fromCharCode(65 + e.key % 26)),
        {}, (_) async => throw StateError('unexpected')), throwsArgumentError);
  });
}
