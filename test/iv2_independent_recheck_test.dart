// Ground-only verification. No app data, provider traffic or real flight inputs.
import 'dart:math' as m;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/aircraft_fuel.dart';
import 'package:freeairway/models/aircraft_planning.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/models/wind_navigation.dart';
import 'package:freeairway/models/route_inputs.dart';
import 'package:freeairway/widgets/aircraft_fuel_widgets.dart';
import 'package:freeairway/widgets/cruise_inputs.dart';
import 'package:latlong2/latlong.dart';

const _rad = m.pi / 180;
typedef _Vec = (double, double, double);
_Vec _xyz(LatLng p) {
  final a = p.latitude * _rad, b = p.longitude * _rad;
  return (m.cos(a) * m.cos(b), m.cos(a) * m.sin(b), m.sin(a));
}

double _dot(_Vec u, _Vec v) => u.$1 * v.$1 + u.$2 * v.$2 + u.$3 * v.$3;
double _norm(_Vec v) => m.sqrt(_dot(v, v));
double _delta(double a, double b) => ((a - b + 180) % 360 - 180).abs();

void main() {
  test('20k chord angles and projected destination bearings', () {
    final rng = m.Random(90210);
    LatLng point() => LatLng(179.98 * rng.nextDouble() - 89.99,
        360 * rng.nextDouble() - 180);
    var distance = 0.0, bearing = 0.0;
    for (var i = 0; i < 20000; i++) {
      final a = point(), b = point(), u = _xyz(a), v = _xyz(b);
      final d = _norm((u.$1 - v.$1, u.$2 - v.$2, u.$3 - v.$3));
      final s = _norm((u.$1 + v.$1, u.$2 + v.$2, u.$3 + v.$3));
      final phi = a.latitude * _rad, lam = a.longitude * _rad;
      final east = (-m.sin(lam), m.cos(lam), 0.0);
      final north = (-m.sin(phi) * m.cos(lam), -m.sin(phi) * m.sin(lam), m.cos(phi));
      final ref = m.atan2(_dot(east, v), _dot(north, v)) / _rad;
      distance = m.max(distance, (distNm(a, b) - 6880.13 * m.atan2(d, s)).abs());
      bearing = m.max(bearing, _delta(initialTrueCourseDegrees(a, b)!, ref));
    }
    debugPrint('RECHECK geometry max NM=$distance deg=$bearing');
    expect(distance, lessThan(1e-7));
    expect(bearing, lessThan(1e-7));
  });

  test('50k forward vector roots, headings and rejected tracks', () {
    final rng = m.Random(271828);
    var mismatches = 0, valid = 0;
    var speedError = 0.0, headingError = 0.0;
    for (var i = 0; i < 50000; i++) {
      final track = 360 * rng.nextDouble(), from = 360 * rng.nextDouble();
      final tas = 45 + 255 * rng.nextDouble(), speed = 350 * rng.nextDouble();
      final e = m.sin(track * _rad), n = m.cos(track * _rad);
      final we = -speed * m.sin(from * _rad), wn = -speed * m.cos(from * _rad);
      final p = e * we + n * wn;
      final disc = p * p + tas * tas - speed * speed;
      final gs = disc <= 0 ? 0.0 : p + m.sqrt(disc);
      final got = solveWindTriangle(track, tas,
          ManualWind.parse(from.toString(), speed.toString()));
      if ((gs > 0) != (got != null)) mismatches++;
      if (got == null || gs <= 0) continue;
      valid++;
      final heading = m.atan2(gs * e - we, gs * n - wn) / _rad;
      speedError = m.max(speedError, (got.groundSpeedKt - gs).abs());
      headingError = m.max(headingError, _delta(got.trueHeading, heading));
    }
    debugPrint('RECHECK wind valid=$valid mismatches=$mismatches max kt=$speedError deg=$headingError');
    expect(mismatches, 0);
    expect(speedError, lessThan(1e-7));
    expect(headingError, lessThan(1e-7));
  });

  testWidgets('unconfirmed first digit must not silently become effective GPH on restart',
      (tester) async {
    const profile = AircraftProfile(id: 'a', name: 'A', source: 'Synthetic',
        ktas: 120, gph: 10, usableGal: 30, taxiGal: 0, extraClimbGal: 0,
        otherGal: 0, reserveMinutes: 30);
    String? durable;
    var fail = false;
    AircraftPlanningStore prefs() => AircraftPlanningStore(
        (_) async => durable, (_) async => null, (key, raw) async {
          if (fail) throw StateError('synthetic failure before commit');
          durable = raw;
        });
    final store = prefs();
    await store.load();
    var state = AircraftPlanning.empty().useBook(AircraftBook.empty().save(profile));
    expect(await store.save(state), isTrue);
    Future<bool>? pending;
    // Mirror main.dart's onRateChanged and store.save with the real field.
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (context, update) => CruiseInputs(
        planning: state, revision: 1, enabled: true,
        onConfirm: () {
          update(() => state = state.confirmReview());
          pending = store.save(state);
        },
        onTasChanged: (_) {},
        onRateChanged: (value) {
          update(() => state = state.edit(state.ktas, value));
          pending = store.save(state);
        },
      ),
    ))));
    final rate = find.byKey(const ValueKey('cruise-gph-1'));
    await tester.enterText(rate, '1');
    await tester.pump();
    expect(await pending!, isTrue);
    final partial = (await prefs().load()).state;
    fail = true;
    await tester.enterText(rate, '12');
    await tester.pump();
    expect(await pending!, isFalse);
    final restored = (await prefs().load()).state;
    double? margin(AircraftPlanning input) => estimateFuelPlan(
        profile: input.book.active, cruiseGph: input.effectiveGph, departureGal: 10,
        cruiseFuelGal: estimateStillAir(120, input.effectiveKtas, input.effectiveGph)?.cruiseFuelGal
    )?.reserveMarginGal;
    expect(partial.gph, 1);
    expect(restored.gph, 1);
    for (final draft in [partial, restored, state]) {
      expect(draft.needsReview, isTrue);
      expect(draft.effectiveGph, isNull);
      expect(draft.effectiveKtas, isNull);
      expect(margin(draft), isNull);
    }
    // A failed confirmation may show the intended values in this session
    // but must never turn the earlier draft into a committed rate.
    await tester.tap(find.text('Confirm both cruise inputs'));
    await tester.pump();
    expect(await pending!, isFalse);
    expect(margin(state), -8);
    expect(margin((await prefs().load()).state), isNull);
    fail = false;
    expect(await store.save(state), isTrue);
    final retried = (await prefs().load()).state;
    expect(retried.effectiveGph, 12);
    expect(margin(retried), -8);
  });

  test('fuel equal to decimal allowances yields zero gross endurance', () {
    const p = AircraftProfile(id: 'a', name: 'A', source: 'Synthetic',
        ktas: 120, gph: 10, usableGal: 30, taxiGal: .1, extraClimbGal: .2,
        otherGal: 0, reserveMinutes: 30);
    final plan = estimateFuelPlan(profile: p, cruiseFuelGal: 10,
        cruiseGph: 10, departureGal: .3)!;
    expect(plan.shortfall, isTrue);
    expect(plan.cruiseEnduranceHours, 0);
  });


  test('new trip clears measured fuel and wind, profile change clears fuel only', () {
    final trip = RouteInputs()
      ..direction = '270'
      ..speed = '30'
      ..editedUtc = DateTime.utc(2026)
      ..source = 'Test'
      ..useWind = true
      ..departure = '15';
    trip.clearDeparture();
    expect(trip.departure, isEmpty);
    expect(trip.useWind, isTrue);
    expect(trip.speed, '30');
    trip.departure = '20';
    trip.resetTrip();
    expect([trip.direction, trip.speed, trip.source, trip.departure], everyElement(isEmpty));
    expect(trip.editedUtc, isNull);
    expect(trip.useWind, isFalse);
    expect(trip.windRevision, 1);
    expect(trip.departureRevision, 2);
  });

  testWidgets('allowance boundary distinguishes zero, deficit and positive endurance', (tester) async {
    const p = AircraftProfile(id: 'a', name: 'A', source: 'Synthetic',
        ktas: 120, gph: 10, usableGal: 30, taxiGal: .1, extraClimbGal: .2,
        otherGal: 0, reserveMinutes: 30);
    FuelPlan plan(double d) => estimateFuelPlan(profile: p, cruiseFuelGal: 10,
        cruiseGph: 10, departureGal: d)!;
    expect(plan(.299).cruiseEnduranceHours, isNull);
    expect(plan(.301).cruiseEnduranceHours, closeTo(.0001, 1e-14));
    for (final (amount, label) in [(.3, '0.00 h'), (.301, '<0.01 h')]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
          child: FuelPlanSummary(plan: plan(amount), reserveMinutes: 30)))));
      expect(find.text('Cruise-equivalent endurance incl. reserve: $label'), findsOneWidget);
    }
    expect(formatDistanceNm(distNm(const LatLng(0,0), const LatLng(0,.0005))), '<0.1 NM');
    expect(formatDistanceNm(0), '0.0 NM');
    expect(formatDistanceNm(double.nan), '—');
  });
}
