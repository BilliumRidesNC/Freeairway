import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/services/aloft_service.dart';
import 'package:freeairway/widgets/aloft_panel.dart';
import 'package:freeairway/widgets/flight_weather_page.dart';
import 'package:http/http.dart' as http;

void main() {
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
}
