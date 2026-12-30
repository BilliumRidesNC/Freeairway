// Ground-only verification. No app data, provider traffic or real flight inputs.
import 'dart:async';
import 'dart:math' as m;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/aircraft_fuel.dart';
import 'package:freeairway/models/aircraft_planning.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/models/wind_navigation.dart';
import 'package:freeairway/services/station_store.dart';
import 'package:freeairway/widgets/cruise_inputs.dart';
import 'package:http/http.dart' as http;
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
        planning: state, revision: 1, enabled: true, onConfirm: () {},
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
    expect(margin(state), -8);
    debugPrint('RECHECK first=${partial.effectiveGph} restored=${restored.effectiveGph} origin=${restored.origin} margin=${margin(restored)} intended=${margin(state)}');
    expect([partial.effectiveGph, restored.effectiveGph], everyElement(anyOf(isNull, 10.0)),
        reason: 'Retain the committed rate or require review before using a draft.');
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

  test('deferred stations must not be reported as attempted HTTP failures', () async {
    final ids = List.generate(200, (i) =>
        'KA${String.fromCharCode(65 + i ~/ 26)}${String.fromCharCode(65 + i % 26)}');
    final sent = <String>{};
    final store = StationStore((uri) async {
      sent.addAll(uri.queryParameters['ids']!.split(','));
      return http.Response('', 429, headers: {'retry-after': '60'});
    }, clock: () => DateTime.utc(2026, 1, 1));
    addTearDown(store.dispose);
    final failures = await store.refresh(ids);
    final failed = ids.where(store.failed).length;
    final attempted = ids.where(store.attempted).length;
    debugPrint('RECHECK sent=${sent.length} attempted=$attempted failed=$failed batches=$failures last=${store.missing(ids.last)}');
    expect([failures, attempted, failed], [1, sent.length, sent.length]);
  });

  test('manual refresh must respect an active provider cooldown', () async {
    var count = 0;
    final store = StationStore((_) async {
      count++;
      return http.Response('', 429, headers: {'retry-after': '60'});
    }, clock: () => DateTime.utc(2026, 1, 1));
    addTearDown(store.dispose);
    await store.refresh(['KAAA']);
    await store.refresh(['KAAA'], force: true);
    expect(count, 1);
  });

  test('concurrent forced refresh should share a pending station request', () async {
    final gate = Completer<http.Response>();
    var calls = 0;
    final store = StationStore((_) {
      calls++;
      return gate.future;
    });
    addTearDown(store.dispose);
    final first = store.refresh(['KAAA']);
    final second = store.refresh(['KAAA'], force: true);
    gate.complete(http.Response('', 204));
    await Future.wait([first, second]);
    expect(store.busy, isFalse);
    expect(calls, 1);
  });
}
