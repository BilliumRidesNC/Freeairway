import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/widgets/flight_weather_page.dart';

void main() {
  testWidgets('wind fetch stays above Android navigation inset', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);

    for (final demo in [false, true]) {
      await tester.pumpWidget(MaterialApp(home: FlightWeatherPage(
        key: ValueKey(demo), demo: demo, initial: const {},
        waypoints: const [
          WeatherWaypoint('KGSO', 'KGSO'),
          WeatherWaypoint('KCLT', 'KCLT'),
          WeatherWaypoint('KATL', 'KATL'),
        ],
      )));
      await tester.pumpAndSettle();
      final label = find.text(demo ? 'Wind table disabled in demo mode' : 'Fetch raw wind table');
      await tester.scrollUntilVisible(label, 300, scrollable: find.byType(Scrollable));
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      final button = find.ancestor(of: label, matching: find.byType(OutlinedButton));
      expect(tester.getRect(button).bottom, lessThanOrEqualTo(592));
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.widget<OutlinedButton>(button).onPressed != null, !demo);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
