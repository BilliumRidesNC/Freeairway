import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/main.dart' hide main;
import 'package:freeairway/models/airport_visibility.dart';

void main() {
  late Map<String, String> index, aliases;
  late Map<String, Waypoint> catalog;

  setUpAll(() {
    Map<String, dynamic> load(String name) =>
        jsonDecode(File('assets/data/$name').readAsStringSync()) as Map<String, dynamic>;
    final manifest = load('manifest.json');
    index = Map<String, String>.from(manifest['stateById'] as Map);
    aliases = Map<String, String>.from(manifest['airportByLocalId'] as Map);
    catalog = {};
    for (final pack in manifest['packs'] as List) {
      for (final row in load(pack['file'] as String)['waypoints'] as List) {
        final w = Waypoint.fromJson(row as Map<String, dynamic>);
        catalog[w.id] = w;
      }
    }
  });

  Future<List<Waypoint>> hidden(List<String> ids) async => [for (final id in ids) catalog[id]!];

  test('all local identifiers resolve without overriding any canonical ID', () async {
    var collisions = 0;
    for (final entry in aliases.entries) {
      final id = entry.key;
      final exact = await exactWaypointMatches(id, index, aliases, const [], hidden);
      expect(exact.first.id, entry.value);
      expect(exact.first.isVor, isFalse);
      if (index.containsKey(id)) {
        collisions++;
        expect(exact.last.isVor, isTrue);
        expect(exact.last.id, id);
        expect(exact, hasLength(2));
      } else {
        expect(exact, hasLength(1));
      }
    }
    expect(aliases, hasLength(2588));
    expect(collisions, 435);
  });

  test('hidden airport and visible navaid both resolve, saved IDs bypass aliases', () async {
    final nav = catalog['GSO']!;
    final airport = catalog['KGSO']!;
    final matches = await exactWaypointMatches(' gSo ', index, aliases, [nav], (ids) async {
      expect(ids, ['KGSO']);
      return [airport];
    });
    expect(matches, [airport, nav]);
    expect(restoreRoute(['GSO', 'KGSO', 'GSO'], matches), [nav, airport, nav]);
    expect(await exactWaypointMatches('KGSO', index, aliases, [nav], hidden), [airport]);
    expect((await exactWaypointMatches('ANC', index, aliases, const [], hidden)).first.id, 'PANC');
    expect((await exactWaypointMatches('HNL', index, aliases, const [], hidden)).first.id, 'PHNL');
    expect(await exactWaypointMatches('missing', index, aliases, const [], hidden), isEmpty);
  });

  test('a missing or incorrect second candidate cannot silently select the first', () async {
    for (final mapping in [aliases, {'GSO': 'KRDU'}]) {
      await expectLater(exactWaypointMatches('GSO', index, mapping, [catalog['GSO']!],
          mapping == aliases ? (_) async => <Waypoint>[] : hidden), throwsFormatException);
    }
  });

  testWidgets('the choice sheet can cancel and select either ID', (tester) async {
    Waypoint? selected;
    final points = [catalog['KGSO']!, catalog['GSO']!];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          selected = await showModalBottomSheet<Waypoint>(context: context,
            builder: (_) => WaypointChoices('GSO', points));
        },
        child: const Text('Search'),
      ),
    ))));
    for (final label in ['Cancel', 'AIRPORT • KGSO', 'NAVAID • GSO']) {
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      expect(find.textContaining('OPERATIONAL RESTRICTED'), findsOneWidget);
      await tester.tap(find.textContaining(label));
      await tester.pumpAndSettle();
      expect(selected?.id, label == 'Cancel' ? isNull : label.split(' ').last);
    }
  });

  testWidgets('non-public navaid stays inspectable without an offered frequency', (tester) async {
    final w = catalog['TQQ']!;
    expect(w.canAdd, isFalse);
    expect(restoreRoute(['TQQ'], [w]), [w]);
    expect(catalog['GSO']!.canAdd, isTrue);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WaypointDetails(w))));
    expect(find.textContaining('NON-PUBLIC'), findsOneWidget);
    expect(find.textContaining('MHz'), findsNothing);
  });

  test('mixed surfaces and marker filters retain route and search identity', () async {
    final mixed = catalog['KHDL']!;
    final partial = catalog['F82']!;
    expect(mixed.surfaces, containsAll(['ASPH', 'TURF']));
    expect(mixed.airportType, AirportType.publicPaved);
    expect(partial.airportType, AirportType.unknown);
    final filter = AirportVisibility([AirportType.publicPaved]);
    bool visible(Waypoint w, {bool keep = false}) => filter.shows(
      type: w.airportType, isVor: w.isVor, protected: keep, routeOnly: false);
    expect(visible(mixed), isTrue);
    expect(visible(partial), isFalse);
    expect(visible(partial, keep: true), isTrue);
    expect(await exactWaypointMatches('F82', index, aliases, const [], hidden), [partial]);
  });

  testWidgets('multiple surfaces do not imply the maximum length is all paved', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WaypointDetails(catalog['KHDL']!))));
    expect(find.textContaining('ASPH, TURF'), findsOneWidget);
    expect(find.textContaining('across all surfaces'), findsOneWidget);
  });

  testWidgets('airport data fits narrow screens and explicitly names omitted service', (tester) async {
    for (final id in ['KGSO', 'KHBI', '07AL']) {
      final w = catalog[id]!;
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: 270,
        child: SingleChildScrollView(child: WaypointDetails(w))))));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Surface codes'), findsOneWidget);
      if (id == 'KGSO') expect(find.textContaining('925.5 ft MSL'), findsOneWidget);
      if (id == 'KHBI') expect(find.textContaining('5,501 ft (physical max)'), findsOneWidget);
      if (id == '07AL') {
        expect(find.textContaining('CTAF assignment omitted'), findsOneWidget);
        expect(find.textContaining('34.5'), findsNothing);
      }
    }
  });
}
