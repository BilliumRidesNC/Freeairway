import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/wind_navigation.dart';
import 'package:latlong2/latlong.dart';

void main() {
  // Independent spherical PROJ geod_direct at 20000 equal-distance
  // midpoints per leg. Solve speed from the along-track wind projection.
  for (final (a, b, tas, speed, from, hours) in const [
    (LatLng(45, 0), LatLng(45, 15), 120.0, '40', '180', 5.621742277968),
    (LatLng(70, 0), LatLng(70, 30), 120.0, '50', '180', 5.602309322378),
    (LatLng(-55, 170), LatLng(-62, -152), 105.0, '55', '5', 11.941035930514),
    (LatLng(89, 5), LatLng(89, 179), 90.0, '65', '270', 1.617307464239),
  ]) {
    test('local-course reference from ${a.latitude} degrees', () {
      final leg = estimateWindLeg(a, b, tas, 10, ManualWind.parse(from, speed));
      expect(leg.hours, closeTo(hours, 1e-7));
      expect(leg.cruiseFuelGal, closeTo(10 * hours, 1e-6));
    });
  }

  test('initial solution cannot mask an impossible later course', () {
    final wind = ManualWind.parse('180', '110');
    const a = LatLng(70, 0), b = LatLng(70, 90);
    final leg = estimateWindLeg(a, b, 100, 10, wind);
    expect(leg.triangle, isNull);
    expect(leg.hours, isNull);
    expect(leg.cruiseFuelGal, isNull);
    final valid = estimateWindLeg(const LatLng(60, 0), a, 100, 10, wind);
    expect(valid.hours, isNotNull);
    final route = sumWindLegs([valid, leg]);
    expect(route.hours, isNull);
    expect(route.cruiseFuelGal, isNull);
  });

  test('reject polar crossing with undefined local true wind reference', () {
    expect(estimateWindLeg(const LatLng(80, 0), const LatLng(80, 180),
        120, 10, ManualWind.parse('20', '10')).hours, isNull);
  });
}
