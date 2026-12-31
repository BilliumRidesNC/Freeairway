import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/services/aloft_service.dart';
import 'package:freeairway/services/station_store.dart';
import 'package:freeairway/widgets/aloft_panel.dart';
import 'package:freeairway/widgets/flight_weather_page.dart';
import 'package:http/http.dart' as http;
import 'support/metar_fixture.dart';

void main() {
  testWidgets('map listener and route details expire together without a second request', (tester) async {
    final observed = DateTime.utc(2026,12,31,12);
    var now = observed.add(const Duration(minutes:90));
    var calls = 0, notifications = 0;
    final store = StationStore((_) async {
      calls++;
      return http.Response(jsonEncode([
        fixtureMetar('KBDN',observed),fixtureMetar('KRDM',observed),
      ]),200);
    }, clock: () => now);
    store.addListener(() { notifications++; });
    await store.refresh(['KBDN','KRDM'],viewport:true);
    await tester.pumpWidget(MaterialApp(home: FlightWeatherPage(
      store:store,initial:const {},demo:false,
      waypoints:const [WeatherWaypoint('KBDN','KBDN')],corridor:const ['KRDM'],
    )));
    expect(find.text('METAR • CURRENT • VFR'),findsOneWidget);
    expect(find.text('1 / 1 additional stations current'),findsOneWidget);
    final before = notifications;
    now = now.add(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(notifications,before + 1);
    expect(find.text('METAR • STALE'),findsOneWidget);
    expect(find.text('0 / 1 additional stations current'),findsOneWidget);
    expect(store['KBDN']!.obsTime,observed);
    expect(calls,1);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets('limited coverage is visible even with zero nearby stations', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: FlightWeatherPage(
      initial:{},demo:false,limitedCorridor:true,
      waypoints:[WeatherWaypoint('KDLS','KDLS'), WeatherWaypoint('KLMT','KLMT')],
    )));
    expect(find.textContaining('Corridor limited to loaded regions'),findsOneWidget);
    expect(find.textContaining('including hidden states'),findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a map recovery clears a route-page METAR failure without reopening', (tester) async {
    var fail = true;
    final store = StationStore((_) async => fail ? http.Response('',400) :
        http.Response(jsonEncode([fixtureMetar('KBDN',DateTime.now().toUtc())]),200),
        wait: (_) async {});
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(home: FlightWeatherPage(
      store:store, initial:const {}, demo:false,
      waypoints:const [WeatherWaypoint('VOR',null)], corridor:const ['KBDN'],
    )));
    await tester.tap(find.text('Refresh METARs & TAFs'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Failed stations: 1'),findsOneWidget);
    fail = false;
    await store.refresh(['KBDN'], viewport:true, force:true);
    await tester.pumpAndSettle();
    expect(find.text('1 / 1 additional stations current'),findsOneWidget);
    expect(find.textContaining('Failed stations:'),findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('corridor counts unique eligible stations outside the route only', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: FlightWeatherPage(
      initial:{},demo:false,waypoints:[WeatherWaypoint('KDLS','KDLS')],
      corridor:['KDLS','KBDN','KRDM','KBDN','7NC9'],
    )));
    expect(find.text('0 / 2 additional stations current'),findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('NIL and rejected TAFs are distinct from an empty or failed request',
      (tester) async {
    final now = DateTime.now().toUtc();
    final stamp = [now.day, now.hour, now.minute]
        .map((n) => n.toString().padLeft(2, '0')).join();
    await tester.binding.setSurfaceSize(const Size(600, 1450));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: FlightWeatherPage(
      waypoints: const [WeatherWaypoint('KAAA','KAAA'), WeatherWaypoint('KBBB','KBBB')],
      demo: false, initial: const {},
      request: (uri) async => uri.path.endsWith('/metar') ? http.Response('', 204)
          : http.Response(jsonEncode([
              for (final id in ['KAAA','KBBB'])
                {'icaoId': id, 'rawTAF': 'TAF KAAA ${stamp}Z NIL',
                 'issueTime': now.toIso8601String()},
            ]), 200),
    )));
    await tester.tap(find.text('Refresh METARs & TAFs'));
    await tester.pumpAndSettle();
    expect(find.textContaining('NIL • No forecast issued'), findsOneWidget);
    expect(find.textContaining('TAF rejected.'), findsOneWidget);
    expect(find.textContaining('No forecast available from refresh'), findsNothing);
    expect(find.textContaining('TAF request failed'), findsNothing);
    expect(find.textContaining('Valid: unknown'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('old but in-window amendment prompts a check for updates', (tester) async {
    final now = DateTime.now().toUtc();
    final issue = DateTime.utc(now.year, now.month, now.day, now.hour)
        .subtract(const Duration(hours: 7));
    final end = issue.add(const Duration(hours: 24));
    String dh(DateTime t) => [t.day, t.hour].map((n) => n.toString().padLeft(2,'0')).join();
    await tester.pumpWidget(MaterialApp(home: FlightWeatherPage(
      waypoints: const [WeatherWaypoint('KAAA','KAAA')],
      demo: false, initial: const {},
      request: (uri) async => uri.path.endsWith('/metar') ? http.Response('', 204)
          : http.Response(jsonEncode([{
            'icaoId': 'KAAA', 'issueTime': issue.toIso8601String(),
            'validTimeFrom': issue.toIso8601String(), 'validTimeTo': end.toIso8601String(),
            'rawTAF': 'TAF AMD KAAA ${dh(issue)}00Z ${dh(issue)}/${dh(end)} 27010KT P6SM SKC',
          }]), 200),
    )));
    await tester.tap(find.text('Refresh METARs & TAFs'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Amended • Within stated validity window'), findsOneWidget);
    expect(find.textContaining('Check for updates.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('late wind response cannot populate a new waypoint', (tester) async {
    final pending = Completer<Profile>();
    final when = DateTime.now().toUtc().add(const Duration(hours: 1));
    final profile = {when: [(pressure: 850, feet: 5000, direction: 270, knots: 20.0, celsius: -3.0)]};
    Widget page(String id) => MaterialApp(home: Scaffold(body: ListView(children: [
      AloftPanel(id, 36, id == 'KAAA' ? -80 : -79,
          loader: (lat, lon) async => lon == -80 ? await pending.future : profile),
    ])));
    await tester.pumpWidget(page('KAAA'));
    await tester.tap(find.textContaining('Winds & temperature aloft'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load forecast'));
    await tester.pump();
    await tester.pumpWidget(page('KBBB'));
    pending.complete(profile);
    await tester.pumpAndSettle();
    expect(find.text('270°T / 20 kt'), findsNothing);
    await tester.tap(find.text('Load forecast'));
    await tester.pumpAndSettle();
    expect(find.text('270°T / 20 kt'), findsOneWidget);
    expect(find.text('5000 ft (850 hPa)'), findsOneWidget);
    expect(find.textContaining('No navlog changes.'), findsOneWidget);
  });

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
