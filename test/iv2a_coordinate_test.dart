import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/main.dart' show Waypoint;
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/models/wind_navigation.dart';
import 'package:latlong2/latlong.dart';

void main() {
  const origin = LatLng(0, 0);
  const east = LatLng(0, 1);
  final calm = ManualWind.parse('', '0');
  final invalid = [
    for (final x in [double.nan, double.infinity, double.negativeInfinity,
        90.0001, -90.0001, 95.0]) LatLng(x, 0),
    for (final y in [double.nan, double.infinity, double.negativeInfinity,
        180.0001, -180.0001]) LatLng(0, y),
  ];

  test('invalid endpoints never produce a finite distance, course or plan', () {
    for (final bad in invalid) {
      for (final (a, b) in [(bad, origin), (origin, bad)]) {
        final d = distNm(a, b);
        expect(d.isFinite, isFalse);
        expect(initialTrueCourseDegrees(a, b), isNull);
        expect(trueCourse(a, b), isNull);
        expect(estimateStillAir(distNm(origin, east) + d, 120, 9.2), isNull);
        final leg = estimateWindLeg(a, b, 120, 9.2, calm);
        expect(leg.triangle, isNull);
        final totals = sumWindLegs([
          estimateWindLeg(origin, east, 120, 9.2, calm), leg,
        ]);
        expect(totals.hours, isNull);
        expect(totals.cruiseFuelGal, isNull);
      }
    }
  });

  test('catalog rejects malformed coordinates before planning', () {
    for (final bad in invalid) {
      expect(() => Waypoint.fromJson({
        'id': 'TEST', 'lat': bad.latitude, 'lon': bad.longitude,
      }), throwsFormatException);
    }
    for (final value in [null, '0', false]) {
      expect(() => Waypoint.fromJson({'id': 'TEST', 'lat': value, 'lon': 0}),
          throwsFormatException);
    }
  });

  test('date line aliases coincide and valid crossings use the short arc', () {
    const a = LatLng(20, 180), b = LatLng(20, -180);
    expect(distNm(a, b), 0);
    expect(trueCourse(a, b), isNull);
    expect(distNm(const LatLng(0, 179.5), const LatLng(0, -179.5)),
        closeTo(math.pi * earthRadiusNm / 180, 1e-8));
    expect(trueCourse(const LatLng(0, 179.5), const LatLng(0, -179.5)), 90);
  });

  test('polar departure has no unique heading and keeps valid distance', () {
    for (final lat in [-90.0, 90.0]) {
      for (final lon in [0.0, 90.0, -180.0]) {
        final pole = LatLng(lat, lon);
        expect(distNm(pole, origin), closeTo(math.pi * earthRadiusNm / 2, 1e-8));
        expect(distNm(pole, LatLng(lat, 15)), 0);
        expect(initialTrueCourseDegrees(pole, origin), isNull);
        expect(estimateWindLeg(pole, origin, 120, 9.2, calm).hours, isNull);
      }
    }
  });

  test('near antipodal distance preserves the last millionth of a degree', () {
    const b = LatLng(0, 179.999999);
    expect(distNm(origin, b), closeTo(earthRadiusNm * math.pi * 179.999999 / 180, 1e-8));
    expect(trueCourse(origin, b), 90);
    expect(trueCourse(origin, const LatLng(0, 180)), isNull);
  });

  test('nonzero text underflow never becomes calm or a north wind', () {
    for (final s in ['1e-999', '-1e-999']) {
      expect(ManualWind.parse('', s), isNull);
      expect(ManualWind.parse('90', s), isNull);
      expect(ManualWind.parse(s, '12'), isNull);
    }
    expect(ManualWind.parse('', '0.0')!.speedKt, 0);
    expect(ManualWind.parse('360', '12')!.fromTrue, 0);
  });
}
