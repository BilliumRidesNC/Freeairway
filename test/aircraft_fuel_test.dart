import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/aircraft_fuel.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/models/wind_navigation.dart';
import 'package:freeairway/widgets/aircraft_fuel_widgets.dart';
import 'package:latlong2/latlong.dart';

// Synthetic data, unrelated to any real aircraft.
const profile = AircraftProfile(id: 'a', name: 'Test A', source: 'Synthetic',
  ktas: 100, gph: 10, usableGal: 40, taxiGal: 1, extraClimbGal: 2,
  otherGal: 1, reserveMinutes: 45);
const second = AircraftProfile(id: 'b', name: 'Test B', source: '',
  ktas: 120, gph: 8, usableGal: 30, taxiGal: 0, extraClimbGal: 0,
  otherGal: 0, reserveMinutes: 30);

FuelPlan? plan({double? fuel = 20, double? gph = 10, double? departure = 40,
  AircraftProfile? aircraft = profile}) => estimateFuelPlan(
  profile: aircraft, cruiseFuelGal: fuel, cruiseGph: gph, departureGal: departure);

void main() {
  test('complete estimate adds explicit allowances and reserve, no rounding before sum', () {
    final p = plan()!;
    expect(p.cruiseGal, 20);
    expect(p.expectedBurnGal, 24);
    expect(p.reserveGal, 7.5);
    expect(p.requiredGal, 31.5);
    expect(p.estimatedRemainingGal, 16);
    expect(p.reserveMarginGal, 8.5);
    expect(p.cruiseEnduranceHours, closeTo(3.6, 1e-12));
    expect(p.shortfall, false);
    expect(p.exceedsCapacity, false);
  });

  test('capacity, reserve and burn shortfalls are separate', () {
    expect(plan(departure: 30)!.reserveMarginGal, -1.5);
    expect(plan(departure: 30)!.shortfall, true);
    expect(plan(departure: 5)!.estimatedRemainingGal, -19);
    expect(plan(fuel: 40)!.exceedsCapacity, true);
    expect(plan(departure: 31.5)!.reserveMarginGal, 0);
    expect(plan(departure: 0)!.shortfall, true);
    expect(plan(departure: 0)!.cruiseEnduranceHours, isNull);
  });

  test('unknown and invalid departure do not become full capacity or zero', () {
    for (final value in [null, -1.0, 41.0, double.nan, double.infinity]) {
      final p = plan(departure: value)!;
      expect(p.requiredGal, 31.5);
      expect(p.departureGal, isNull);
      expect(p.estimatedRemainingGal, isNull);
      expect(p.reserveMarginGal, isNull);
      expect(p.cruiseEnduranceHours, isNull);
    }
  });

  test('missing or nonfinite cruise, profile or rate suppresses plan', () {
    for (final value in [null, 0.0, -1.0, double.nan, double.infinity, 1e100]) {
      expect(plan(fuel: value), isNull);
      expect(plan(gph: value), isNull);
    }
    expect(plan(aircraft: null), isNull);
    expect(parseFuelNumber(''), isNull);
    expect(parseFuelNumber('NaN'), isNull);
    expect(parseFuelNumber('0'), 0);
    expect(AircraftProfile.fromJson({...profile.toJson(), 'reserveMinutes': 0}), isNull);
    expect(AircraftProfile.fromJson({...profile.toJson(), 'usableGal': -5}), isNull);
  });

  test('selected basis uses complete still or wind totals and actual cruise override', () {
    const a = LatLng(0,0), b = LatLng(0, 2);
    final still = estimateStillAir(distNm(a,b), 100, 12)!;
    final wind = sumWindLegs([estimateWindLeg(a,b,100,12,ManualWind.parse('090','20'))]);
    final s = plan(fuel: still.cruiseFuelGal, gph: 12)!;
    final w = plan(fuel: wind.cruiseFuelGal, gph: 12)!;
    expect(w.requiredGal, greaterThan(s.requiredGal));
    expect(s.reserveGal, 9);
    final invalid = sumWindLegs([estimateWindLeg(a,b,100,12,ManualWind.parse('090','120'))]);
    expect(plan(fuel: invalid.cruiseFuelGal, gph: 12), isNull);
  });

  test('profile book persistence, selection, replacement, deletion and corrupt rejection', () {
    final book = AircraftBook.empty().save(profile).save(second).select('a');
    final restored = AircraftBook.fromJson(jsonDecode(jsonEncode(book.toJson())))!;
    expect(restored.active!.name, 'Test A');
    expect(restored.profiles.length, 2);
    expect(restored.select(null).active, isNull);
    expect(restored.save(profile).profiles.length, 2);
    expect(restored.delete('a').active, isNull);
    expect(restored.delete('a').profiles.single.id, 'b');
    expect(AircraftBook.fromJson({'version':1,'profiles':[profile.toJson(),profile.toJson()],'activeId':'a'}), isNull);
    expect(AircraftBook.fromJson({'version':1,'profiles':[profile.toJson()],'activeId':'missing'}), isNull);
    expect(AircraftBook.fromJson({'version':1,'profiles':[{}]}), isNull);
  });

  testWidgets('profile form does not accept blank required fields', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) =>
      TextButton(onPressed: () => showDialog<AircraftProfile>(context: context,
        builder: (_) => const AircraftProfileDialog(newId: 'x')), child: const Text('Open'))))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save & use'));
    await tester.pumpAndSettle();
    expect(find.text('Enter an aircraft name'), findsOneWidget);
    expect(find.text('New aircraft profile'), findsOneWidget);
  });

  testWidgets('summary reports shortfall without flight-safety approval', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: FuelPlanSummary(plan: plan(departure: 30)!, reserveMinutes: 45)))));
    expect(find.text('Shortfall vs chosen reserve'), findsOneWidget);
    expect(find.text('1.50 gal'), findsOneWidget);
    expect(find.text('31.50 gal'), findsOneWidget);
  });
}
