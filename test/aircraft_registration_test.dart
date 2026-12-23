import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:freeairway/widgets/aircraft_fuel_widgets.dart';
import 'package:freeairway/models/aircraft_registration.dart';
import 'package:freeairway/models/aircraft_fuel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('bundled real FAA registry shard yields exact identity', () async {
    final bytes = await rootBundle.load('assets/data/aircraft_registry_1.json.gz');
    final data = jsonDecode(utf8.decode(gzip.decode(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes)))) as Map;
    final records = data['records'] as Map;
    final tail = records.keys.first as String;
    final row = records[tail] as List;
    final match = await lookupRegistry(tail);
    expect(match, isNotNull);
    expect(match!.tail, tail);
    expect(match.manufacturer, row[0]);
    expect(match.model, row[1]);
    expect(match.serial, row[2]);
    expect(match.sourceDate, data['sourceDate']);
  });
  Uint8List shard(Map<String, Object> records) => Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode({
    'version': 1, 'sourceDate': '2026-01-01', 'records': records,
  }))));
  testWidgets('lookup requires explicit acceptance and leaves performance empty', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AircraftProfileDialog(
      newId: 'test', lookup: (tail) async => decodeRegistryShard((tail,
        shard({'N123AB': ['TEST', 'MODEL', 'S1', '', '', '', '1000001']}))),
    ))));
    await tester.enterText(find.byType(TextField).first, 'N123AB');
    await tester.tap(find.text('Look up aircraft'));
    await tester.pumpAndSettle();
    expect(find.text('N123AB • TEST MODEL'), findsOneWidget);
    final name = find.widgetWithText(TextFormField, 'Aircraft name / registration');
    expect(tester.widget<TextFormField>(name).controller!.text, isEmpty);
    await tester.ensureVisible(find.text('Use aircraft identity'));
    await tester.tap(find.text('Use aircraft identity'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(name).controller!.text, 'N123AB • TEST MODEL');
    final cruise = find.widgetWithText(TextFormField, 'Cruise KTAS');
    expect(tester.widget<TextFormField>(cruise).controller!.text, isEmpty);
  });
  test('strict US N-number normalization', () {
    for (final tail in ['N1', 'N12345', 'N123AB', 'N1234A', 'N9Z']) {
      expect(normalizeNNumber(' ${tail.toLowerCase()} '), tail);
    }
    for (final tail in ['123AB', 'N0', 'N12IO', 'N1234AB', 'N123456', 'NABC', 'N1A2', 'N1-2']) {
      expect(normalizeNNumber(tail), isNull);
    }
  });
  test('exact registry record, missing match, malformed record, saved identity', () {
    final bytes = shard({'N123AB': ['TEST', 'MODEL', 'S1', '', '', '', '1000001']});
    final match = decodeRegistryShard(('N123AB', bytes))!;
    expect(match.model, 'MODEL');
    expect(match.sourceDate, '2026-01-01');
    expect(decodeRegistryShard(('N123AC', bytes)), isNull);
    expect(() => decodeRegistryShard(('N123AB', shard({'N123AB': ['broken']}))), throwsFormatException);
    final profile = AircraftProfile(id: 'p', name: 'test', source: 'pilot reference',
      registration: match, ktas: 100, gph: 10, usableGal: 40, taxiGal: 0,
      extraClimbGal: 0, otherGal: 0, reserveMinutes: 45);
    final json = profile.toJson();
    expect(AircraftProfile.fromJson(json)!.registration!.serial, 'S1');
    json.remove('registration');
    expect(AircraftProfile.fromJson(json)!.registration, isNull);
    json['registration'] = {'tail': 'invalid'};
    expect(AircraftProfile.fromJson(json), isNull);
  });
}
