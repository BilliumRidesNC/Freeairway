import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:latlong2/latlong.dart';

void main() {
  group('Spherical navigation against independent PROJ geodesic references', () {
    // Generated using pyproj.Geod(a=3440.065*1852, f=0).inv with synthetic
    // coordinates; exact spherical model, not an operational flight route.
    test('diagonal leg in the eastern US', () {
      const a = LatLng(35, -80);
      const b = LatLng(36, -79);
      expect(distNm(a, b), closeTo(77.42044313389336, 1e-6));
      expect(trueCourse(a, b), 39);
      expect(distNm(b, a), closeTo(distNm(a, b), 1e-6));
    });

    test('multi-leg route distances add without rounding', () {
      const a = LatLng(35, -80);
      const b = LatLng(36, -79);
      const c = LatLng(34, -78);
      expect(distNm(b, c), closeTo(129.7601475085324, 1e-6));
      expect(trueCourse(b, c), 157);
      final total = distNm(a, b) + distNm(b, c);
      expect(total, closeTo(207.18059064242576, 1e-6));
      final estimate = estimateStillAir(total, 100, 5)!;
      expect(estimate.hours, closeTo(2.0718059064242576, 1e-9));
      expect(estimate.cruiseFuelGal, closeTo(10.359029532121288, 1e-9));
    });

    test('antimeridian crossing takes the short arc in both directions', () {
      const a = LatLng(0, 179);
      const b = LatLng(0, -179);
      expect(distNm(a, b), closeTo(120.08092146523747, 1e-6));
      expect(trueCourse(a, b), 90);
      expect(trueCourse(b, a), 270);
    });

    test('high latitude leg', () {
      const a = LatLng(89, 0);
      const b = LatLng(89, 90);
      expect(distNm(a, b), closeTo(84.90787832134201, 1e-6));
      expect(trueCourse(a, b), 45);
    });

    test('coincident and antipodal points have undefined course', () {
      const a = LatLng(0, 0);
      expect(distNm(a, a), 0);
      expect(trueCourse(a, a), isNull);
      expect(distNm(a, const LatLng(0, 180)), closeTo(10807.282931871372, 1e-5));
      expect(trueCourse(a, const LatLng(0, 180)), isNull);
    });

    test('north course wraps to zero rather than 360', () {
      expect(trueCourse(const LatLng(0, 0), const LatLng(1, -0.0001)), 0);
    });
  });

  group('Still-air cruise estimates', () {
    test('FAA PHAK chapter 16 numerical example: 400 NM, 100 kt, 5 GPH', () {
      final result = estimateStillAir(400, 100, 5)!;
      expect(result.hours, 4);
      expect(result.cruiseFuelGal, 20);
      expect(formatEte(result.hours), '4:00');
    });

    test('precision and rounding at minute rollover', () {
      final result = estimateStillAir(125, 100.5, 5.25)!;
      expect(result.hours, closeTo(125 / 100.5, 1e-12));
      expect(result.cruiseFuelGal, closeTo(125 / 100.5 * 5.25, 1e-12));
      expect(formatEte(59.5 / 60), '1:00');
    });

    test('invalid and nonfinite performance inputs are rejected', () {
      for (final input in <double?>[null, 0, -1, double.nan, double.infinity]) {
        expect(estimateStillAir(100, input, 5), isNull);
        expect(estimateStillAir(100, 100, input), isNull);
      }
      expect(estimateStillAir(-1, 100, 5), isNull);
      expect(estimateStillAir(double.nan, 100, 5), isNull);
    });

    test('overflow, underflow, and unrepresentable time are rejected', () {
      expect(estimateStillAir(100, 1e-308, 5), isNull);
      expect(estimateStillAir(100, 1e-20, 5), isNull);
      expect(estimateStillAir(100, 1, 1e308), isNull);
      expect(estimateStillAir(1e-300, 1e308, 5), isNull);
    });
  });
}
