import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/services/station_store.dart';
import 'package:freeairway/widgets/flight_weather_page.dart';
import 'package:http/http.dart' as http;
import 'support/metar_fixture.dart';

void main() {
  testWidgets('a fresh report with inconsistent category shows raw text and a warning',
      (tester) async {
    final row = fixtureMetar('KAAA', DateTime.now().toUtc(), category: 'IFR')
      ..['fltCat'] = 'VFR';
    final store = StationStore((_) async => http.Response(jsonEncode([row]), 200));
    await store.refresh(['KAAA']);
    await tester.pumpWidget(MaterialApp(home: FlightWeatherPage(
      store: store, initial: const {}, demo: false,
      waypoints: const [WeatherWaypoint('KAAA', 'KAAA')],
    )));
    expect(find.textContaining('Category unavailable'), findsOneWidget);
    expect(find.textContaining('CURRENT • VFR'), findsNothing);
    expect(find.text(row['rawOb']! as String, findRichText: true), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets('a rejected observation is distinct from a request failure',
      (tester) async {
    final row = fixtureMetar('KAAA', DateTime.now().toUtc())
      ..['icaoId'] = 'KBBB';
    final store = StationStore((_) async => http.Response(jsonEncode([row]), 200));
    await tester.pumpWidget(MaterialApp(home: FlightWeatherPage(
      store: store, initial: const {}, demo: false,
      waypoints: const [WeatherWaypoint('VOR', null)],
      corridor: const ['KBBB'],
    )));
    await tester.tap(find.text('Refresh METARs & TAFs'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Invalid or conflicting METARs: 1'), findsOneWidget);
    expect(find.textContaining('METAR request failed'), findsNothing);
    expect(store.missing('KBBB'), 'Invalid or conflicting METAR');
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets('route weather reports deferral without inventing a no-report result',
      (tester) async {
    var calls = 0;
    final store = StationStore((_) async {
      calls++;
      return http.Response('', 429, headers: {'retry-after': '120'});
    });
    await store.refresh(['KAAA']);
    await tester.pumpWidget(MaterialApp(home: FlightWeatherPage(
      store: store, initial: const {}, demo: false,
      waypoints: const [WeatherWaypoint('KBBB', 'KBBB')],
    )));
    await tester.tap(find.text('Refresh METARs & TAFs'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.textContaining('Deferred stations: 1'), findsOneWidget);
    expect(find.textContaining('No forecast available from refresh.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets('Route weather reads live map changes and sends corridor refresh back',
      (tester) async {
    final time = DateTime.now().toUtc().subtract(const Duration(minutes: 2));
    var n = 0;
    final store = StationStore((uri) async {
      final ids = uri.queryParameters['ids']!.split(',');
      final category = ++n == 1 ? 'VFR' : 'IFR';
      return http.Response(jsonEncode([
        for (final id in ids)
          fixtureMetar(id, time.add(Duration(minutes: n)), category: category)
      ]),200);
    }, wait: (_) async {});
    await tester.pumpWidget(MaterialApp(home: FlightWeatherPage(
      store: store, initial: const {}, demo:false,
      waypoints: const [WeatherWaypoint('VOR',null)],
      corridor: const ['KBDN','KRDM'],
    )));
    await store.refresh(['KBDN']);
    await tester.pump();
    expect(find.text('1 / 2 additional stations current'), findsOneWidget);
    await tester.tap(find.text('Refresh METARs & TAFs'));
    await tester.pumpAndSettle();
    expect(store['KBDN']!.fltCat,'IFR');
    expect(store['KRDM']!.fltCat,'IFR');
    expect(find.text('2 / 2 additional stations current'), findsOneWidget);
    await tester.tap(find.text('Within 25 NM of route'));
    await tester.pumpAndSettle();
    expect(find.text('KBDN • IFR'),findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });
}
