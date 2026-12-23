import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/aircraft_registration.dart';
import 'package:freeairway/models/aircraft_performance_reference.dart';
import 'package:freeairway/widgets/aircraft_fuel_widgets.dart';

AircraftRegistration identity({
  String model = '172S', String maker = 'CESSNA', String year = '2003',
  String engine = 'IO-360-L2A', String engineMaker = 'LYCOMING',
  String serial = '172S9383', String code = '2072439',
}) => AircraftRegistration(tail: 'N383TC', manufacturer: maker,
    model: model, serial: serial, year: year, engineManufacturer: engineMaker,
    engineModel: engine, modelCode: code, sourceDate: '2026-12-21');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('pinned registry examples reach correct references', () async {
    final skyhawk = await lookupRegistry('N383TC');
    final skylane = await lookupRegistry('N3549H');
    expect(AircraftPerformanceReference.forRegistration(skyhawk!), hasLength(2));
    expect(AircraftPerformanceReference.forRegistration(skylane!), hasLength(2));
  });
  test('strict model, engine, year and serial match with paired data', () {
    final refs = AircraftPerformanceReference.forRegistration(identity());
    expect(refs.map((r) => (r.ktas, r.gph, r.usableGal)),
        [(114, 9.0, 53), (108, 8.2, 53)]);
    for (final r in [
      identity(year: ''), identity(year: '2024'), identity(model: '172R'),
      identity(engine: 'I0360 SER'), identity(engineMaker: ''),
      identity(maker: 'OTHER'), identity(serial: '172S8000'),
      identity(serial: '172SABCDE'), identity(code: '0000000'),
    ]) {
      expect(AircraftPerformanceReference.forRegistration(r), isEmpty);
    }
    final turbo = AircraftPerformanceReference.forRegistration(identity(
        model: 'T182T', year: '2001', engine: 'TIO-540-AK1A',
        serial: 'T18208064', code: '2072738'));
    expect(turbo.map((r) => (r.ktas, r.gph, r.usableGal)),
        [(145, 14.5, null), (139, 13.0, null)]);
    expect(AircraftPerformanceReference.forRegistration(identity(
        model: 'T182T', year: '2024', engine: 'TIO-540-AK1A',
        serial: 'T18209159', code: '2072738')), isEmpty);
    for (final r in AircraftPerformanceReference.catalog) {
      expect(r.sourceNote.length, lessThanOrEqualTo(160));
      expect(r.url, startsWith('https://'));
    }
  });

  testWidgets('reference opt-in, paired fill, no overwrite or unrelated inputs', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AircraftProfileDialog(
      newId: 'test', lookup: (_) async => identity(),
    ))));
    await tester.enterText(find.byType(TextField).first, 'N383TC');
    await tester.tap(find.text('Look up aircraft'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Use aircraft identity'));
    await tester.tap(find.text('Use aircraft identity'));
    await tester.pumpAndSettle();
    Finder field(String label) => find.widgetWithText(TextFormField, label);
    String value(String label) => tester.widget<TextFormField>(field(label)).controller!.text;
    expect(value('Cruise KTAS'), isEmpty);
    final option = find.byKey(const ValueKey('172s-1998-r5-6000-2500'));
    await tester.ensureVisible(option);
    await tester.tap(option);
    await tester.pumpAndSettle();
    final apply = find.widgetWithText(FilledButton, 'Apply reference to blank fields');
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    expect(value('Cruise US gal/hr'), isEmpty);
    final confirmation = find.byType(CheckboxListTile);
    await tester.ensureVisible(confirmation);
    await tester.tap(confirmation);
    await tester.pumpAndSettle();
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(value('Cruise KTAS'), '114');
    expect(value('Cruise US gal/hr'), '9.0');
    expect(value('Usable capacity (US gal)'), '53');
    expect(value('Source / notes (optional)'), contains('p5-19'));
    for (final label in ['Taxi / startup (US gal)', 'Extra climb (US gal)',
      'Other fuel (US gal)', 'Reserve (minutes)']) {
      expect(value(label), isEmpty);
    }
    final other = find.byKey(const ValueKey('172s-1998-r5-6000-2400'));
    await tester.ensureVisible(other);
    await tester.tap(other);
    await tester.pumpAndSettle();
    await tester.ensureVisible(confirmation);
    await tester.tap(confirmation);
    await tester.pumpAndSettle();
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(value('Cruise KTAS'), '114');
    expect(value('Cruise US gal/hr'), '9.0');
    expect(find.textContaining('Existing cruise values'), findsOneWidget);
  });
}
