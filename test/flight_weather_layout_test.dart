import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/widgets/flight_weather_page.dart';

void main() {
  testWidgets('official winds link stays above Android navigation inset', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);

    Uri? opened;
    for (final demo in [false, true]) {
      await tester.pumpWidget(MaterialApp(home: FlightWeatherPage(
        key: ValueKey(demo), demo: demo, initial: const {},
        openExternal: (uri) async { opened = uri; return false; },
        waypoints: const [
          WeatherWaypoint('KGSO', 'KGSO'),
          WeatherWaypoint('KCLT', 'KCLT'),
          WeatherWaypoint('KATL', 'KATL'),
        ],
      )));
      await tester.pumpAndSettle();
      final label = find.text(demo ? 'Official winds disabled in demo mode' : 'Open NOAA graphical winds');
      await tester.scrollUntilVisible(label, 300, scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      final button = find.ancestor(of: label, matching: find.byType(OutlinedButton));
      expect(tester.getRect(button).bottom, lessThanOrEqualTo(592));
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.widget<OutlinedButton>(button).onPressed != null, !demo);
      if (!demo) {
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(opened, Uri.https('aviationweather.gov', '/gfa/'));
        expect(find.textContaining('Cannot open browser'), findsOneWidget);
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}
