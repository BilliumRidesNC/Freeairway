import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/services/station_store.dart';
import 'package:freeairway/widgets/flight_weather_page.dart';
import 'package:http/http.dart' as http;

void main() {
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
        for (final id in ids) {
          'icaoId':id, 'obsTime': time.add(Duration(minutes:n)).toIso8601String(),
          'rawOb':'$id test', 'fltCat':category,
        }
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
