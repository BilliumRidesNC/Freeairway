import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/aircraft_fuel.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/models/wind_navigation.dart';
import 'package:latlong2/latlong.dart';

// Synthetic ground tests. PROJ geod_inverse, radius 3440.065 * 1852 m,
// flattening 0. For each initial track unit vector t, bisect speed s in
// [0,151] until |s*t - windVector| = 118. Heading is atan2(east,north)
// of that air vector. Wind blows toward 137 true at 33 kt.
const route = [
  LatLng(35.65, -79.89),
  LatLng(35.21, -80.94),
  LatLng(33.64, -84.43),
  LatLng(35.65, -79.89),
];
const aircraft = AircraftProfile(
  id: 'iv2', name: 'Synthetic', source: 'Test',
  ktas: 118, gph: 8.7, usableGal: 48, taxiGal: .75,
  extraClimbGal: 1, otherGal: .5, reserveMinutes: 45,
);

List<WindLegEstimate> legs(ManualWind? wind) => [
  for (var i = 1; i < route.length; i++)
    estimateWindLeg(route[i-1], route[i], aircraft.ktas, aircraft.gph, wind),
];

FuelPlan? plan(double? cruise) => estimateFuelPlan(
  profile: aircraft, cruiseFuelGal: cruise, cruiseGph: aircraft.gph,
  departureGal: 48,
);

void main() {
  final wind = ManualWind.parse('317', '33');

  test('independent leg distances, courses, headings and speeds', () {
    const expected = [
      (57.763059037, 243.089225779, 258.676569309, 104.514768457),
      (196.857989797, 242.388320288, 258.030870733, 104.872719325),
      (254.620990997, 60.435662510, 44.651926628, 121.218499173),
    ];
    final estimates = legs(wind);
    for (var i = 0; i < expected.length; i++) {
      final a = route[i], b = route[i+1], ref = expected[i];
      final triangle = estimates[i].triangle!;
      expect(distNm(a, b), closeTo(ref.$1, 1e-7));
      expect(initialTrueCourseDegrees(a, b), closeTo(ref.$2, 1e-7));
      expect(triangle.trueHeading, closeTo(ref.$3, 1e-7));
      expect(triangle.groundSpeedKt, closeTo(ref.$4, 1e-7));
    }
  });

  test('date line, southern hemisphere and near-pole PROJ references', () {
    const examples = [
      (LatLng(65, 179.8), LatLng(65.1, -179.7), 14.014547887, 64.406543792),
      (LatLng(-34, 18), LatLng(-33, 17), 78.175339110, 319.898695217),
      (LatLng(89.8, 25), LatLng(89.8, 155), 21.766046945, 25.000133701),
    ];
    for (final (a, b, distance, course) in examples) {
      expect(distNm(a, b), closeTo(distance, 1e-7));
      expect(initialTrueCourseDegrees(a, b), closeTo(course, 1e-7));
    }
  });

  test('reconstruct east and north ground vectors across 1728 combinations', () {
    const rad = math.pi / 180;
    for (var track = 0; track < 360; track += 15) {
      for (var from = 0; from < 360; from += 15) {
        for (final speed in [1, 45, 117]) {
          final w = ManualWind.parse('$from', '$speed');
          final result = solveWindTriangle(track.toDouble(), 118, w)!;
          final h = result.trueHeading * rad;
          final east = 118 * math.sin(h) - speed * math.sin(from * rad);
          final north = 118 * math.cos(h) - speed * math.cos(from * rad);
          final gs = result.groundSpeedKt;
          final why = 'track $track, wind from $from at $speed';
          expect(gs, greaterThan(0), reason: why);
          expect(result.trueHeading, inClosedOpenRange(0, 360), reason: why);
          expect(east, closeTo(gs * math.sin(track * rad), 1e-8), reason: why);
          expect(north, closeTo(gs * math.cos(track * rad), 1e-8), reason: why);
        }
      }
    }
  });

  test('integrated time and fuel agree with independent midpoint references', () {
    final total = sumWindLegs(legs(wind));
    expect(total.hours, closeTo(4.507261795, 1e-7));
    expect(formatEte(total.hours!), '4:30');
    expect(total.cruiseFuelGal, closeTo(39.213177617, 1e-7));
    final p = plan(total.cruiseFuelGal)!;
    expect(p.expectedBurnGal, closeTo(41.463177617, 1e-7));
    expect(p.reserveGal, closeTo(6.525, 1e-9));
    expect(p.requiredGal, closeTo(47.988177617, 1e-7));
    expect(p.estimatedRemainingGal, closeTo(6.536822383, 1e-7));
    expect(p.reserveMarginGal, closeTo(.011822383, 1e-7));
    expect(p.shortfall, isFalse);
    expect(p.exceedsCapacity, isFalse);

    // Preserve the crossover check with a capacity between the new totals.
    const smaller = AircraftProfile(
      id: 'small', name: 'Smaller', source: 'Test',
      ktas: 118, gph: 8.7, usableGal: 47.9, taxiGal: .75,
      extraClimbGal: 1, otherGal: .5, reserveMinutes: 45,
    );
    FuelPlan limited(double? cruise) => estimateFuelPlan(
      profile: smaller, cruiseFuelGal: cruise, cruiseGph: smaller.gph,
      departureGal: smaller.usableGal,
    )!;
    final deficit = limited(total.cruiseFuelGal);
    expect(deficit.reserveMarginGal, closeTo(-.088177617, 1e-7));
    expect(deficit.shortfall, isTrue);
    expect(deficit.exceedsCapacity, isTrue);

    final calm = sumWindLegs(legs(ManualWind.parse('', '0')));
    final still = estimateStillAir(509.242039831, 118, 8.7)!;
    expect(calm.hours, closeTo(still.hours, 1e-7));
    expect(calm.cruiseFuelGal, closeTo(37.545811411, 1e-7));
    expect(limited(still.cruiseFuelGal).shortfall, isFalse);
    expect(limited(still.cruiseFuelGal).exceedsCapacity, isFalse);
    final q = plan(still.cruiseFuelGal)!;
    expect(q.requiredGal, closeTo(46.320811411, 1e-7));
    expect(q.exceedsCapacity, isFalse);
    expect(q.shortfall, isFalse);
  });

  test('one impossible leg prevents a partial route fuel plan', () {
    final w = ManualWind.parse('090', '120');
    const a = LatLng(0, 0), b = LatLng(0, 1);
    final outbound = estimateWindLeg(a, b, 118, 8.7, w);
    final back = estimateWindLeg(b, a, 118, 8.7, w);
    expect(outbound.triangle, isNull);
    expect(back.triangle!.groundSpeedKt, closeTo(238, 1e-9));
    final total = sumWindLegs([outbound, back]);
    expect(total.hours, isNull);
    expect(plan(total.cruiseFuelGal), isNull);
    expect(plan(sumWindLegs(legs(null)).cruiseFuelGal), isNull);
  });

  test('sub-centigallon shortfalls survive display rounding', () {
    for (final delta in [-.001, 0.0, .001]) {
      final p = plan(39.225 + delta)!;
      expect(p.requiredGal.toStringAsFixed(2), '48.00');
      expect(p.shortfall, delta > 0);
      expect(p.exceedsCapacity, delta > 0);
    }
  });
}
