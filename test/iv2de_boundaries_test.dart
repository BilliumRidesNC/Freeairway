import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/aircraft_fuel.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/models/planning_numbers.dart';
import 'package:freeairway/models/wind_navigation.dart';
import 'package:freeairway/widgets/aircraft_fuel_widgets.dart';
import 'package:freeairway/widgets/route_summary_metrics.dart';
import 'package:latlong2/latlong.dart';

const a = LatLng(0, 0), b = LatLng(0, 1);
const profile = AircraftProfile(id: 'boundary', name: 'Synthetic', source: 'Test',
  ktas: 100, gph: 10, usableGal: 16.2, taxiGal: .3, extraClimbGal: .3,
  otherGal: .5, reserveMinutes: 30);
FuelPlan plan(double departure, {double cruise = 10.1}) => estimateFuelPlan(
  profile: profile, cruiseFuelGal: cruise, cruiseGph: 10, departureGal: departure)!;

void main() {
  test('co-located fixes make zero contribution; calm equals still air', () {
    final calm = ManualWind.parse('', '0');
    final zero = estimateWindLeg(a, a, 120, 9.2, calm);
    final moving = estimateWindLeg(a, b, 120, 9.2, calm);
    expect(zero.coLocated, isTrue);
    expect(zero.triangle, isNull);
    expect(zero.hours, 0);
    expect(zero.cruiseFuelGal, 0);
    for (final order in [[zero, moving], [moving, zero], [zero, moving, zero]]) {
      final total = sumWindLegs(order);
      expect(total.hours, closeTo(.500337172771823, 1e-12));
      expect(total.cruiseFuelGal, closeTo(4.603101989500769, 1e-12));
      final still = estimateStillAir(distNm(a,b),120,9.2)!;
      expect(total.hours, still.hours);
      expect(total.cruiseFuelGal, still.cruiseFuelGal);
    }
    expect(sumWindLegs([zero, zero]).hours, isNull);
    expect(sumWindLegs([zero, zero]).cruiseFuelGal, isNull);
    final wind = ManualWind.parse('45','30');
    final zeroWind = estimateWindLeg(a, a, 120, 9.2, wind);
    final realWind = estimateWindLeg(a, b, 120, 9.2, wind);
    expect(sumWindLegs([zeroWind, realWind]).hours, realWind.hours);
    expect(sumWindLegs([zeroWind, realWind]).cruiseFuelGal, realWind.cruiseFuelGal);
    expect(sumWindLegs([zeroWind, const WindLegEstimate(null,null,null)]).hours, isNull);
    final alias = estimateWindLeg(const LatLng(0, -180), const LatLng(0, 180),
      120, 9.2, calm);
    expect(alias.coLocated, isTrue);
    expect(alias.hours, 0);
    expect(sumWindLegs([moving, estimateWindLeg(a, a, 120, null, calm)]).cruiseFuelGal, isNull);
  });

  test('decimal equality does not falsely raise deficit or capacity exceedance', () {
    final equal = plan(16.2);
    expect(equal.requiredGal, closeTo(16.2, 1e-12));
    expect(equal.reserveMarginGal, 0);
    expect(equal.shortfall, isFalse);
    expect(equal.exceedsCapacity, isFalse);
    expect(equal.estimatedRemainingGal, closeTo(5, 1e-12));
    final real = plan(16.199);
    expect(real.reserveMarginGal, closeTo(-.001, 1e-12));
    expect(real.shortfall, isTrue);
    final tooMuch = plan(16.2, cruise: 10.101);
    expect(tooMuch.shortfall, isTrue);
    expect(tooMuch.exceedsCapacity, isTrue);
    expect(tooMuch.reserveMarginGal, closeTo(-.001, 1e-12));
    expect(plan(16.2, cruise:10.099).reserveMarginGal, closeTo(.001, 1e-12));
  });

  testWidgets('fuel margin and capacity warnings distinguish equality and real deficit', (tester) async {
    Future<void> show(FuelPlan p) => tester.pumpWidget(MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: FuelPlanSummary(plan:p,reserveMinutes:30)))));
    await show(plan(16.2));
    expect(find.text('Margin vs chosen reserve'), findsOneWidget);
    expect(find.text('Shortfall vs chosen reserve'), findsNothing);
    expect(find.text('Estimated total exceeds profile usable capacity.'), findsNothing);
    await show(plan(16.199));
    expect(find.text('Shortfall vs chosen reserve'), findsOneWidget);
    expect(find.text('<0.01 gal'), findsOneWidget);
  });

  testWidgets('positive subdisplay-unit estimates remain visibly positive', (tester) async {
    final short = estimateStillAir(distNm(a,const LatLng(0,.005)),120,9.2)!;
    expect(short.hours*60, closeTo(.150101151831547,1e-12));
    final nearHeadwind = solveWindTriangle(90,100,ManualWind.parse('90','99.96'))!;
    expect(nearHeadwind.groundSpeedKt, closeTo(.04,1e-10));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Column(children:[
      RouteSummaryMetrics(distance:'0.3 NM',ete:formatEte(short.hours),
        fuel:formatCruiseFuel(short.cruiseFuelGal)),
      Text(formatGroundSpeed(nearHeadwind.groundSpeedKt)),
    ]))));
    expect(find.text('<1 min'), findsOneWidget);
    expect(find.text('<0.1 gal'), findsOneWidget);
    expect(find.text('<0.1 kt'), findsOneWidget);
    expect(formatEte(0),'0:00');
    expect(formatCruiseFuel(0),'0.0 gal');
    expect(formatGroundSpeed(0),'0.0 kt');
  });

  test('consistent numeric envelope and underflow rejection', () {
    expect(validCruiseTas(minCruiseTasKt), isTrue);
    expect(validCruiseTas(maxCruiseTasKt), isTrue);
    expect(validCruiseRate(minCruiseGph), isTrue);
    expect(validCruiseRate(maxCruiseGph), isTrue);
    for (final bad in <double>[.009,2000.001,1e18,double.nan,double.infinity]) {
      expect(estimateStillAir(60,bad,10), isNull);
      expect(solveWindTriangle(90,bad,ManualWind.parse('90','20')), isNull);
    }
    for (final bad in <double>[.009,10000.001,1e18,double.nan,double.infinity]) {
      expect(estimateStillAir(60,100,bad), isNull);
      expect(estimateWindLeg(a,b,100,bad,ManualWind.parse('','0')).cruiseFuelGal,isNull);
      expect(AircraftProfile.fromJson({...profile.toJson(),'gph':bad}), isNull);
    }
    for (final bad in ['500.001','1e18','1e-999','Infinity','NaN']) {
      expect(ManualWind.parse('90',bad), isNull);
    }
    expect(ManualWind.parse('90','500'), isNotNull);
    expect(ManualWind.parse('','0e-999')!.speedKt,0);
    expect(parseFuelNumber('1e-999'),isNull);
    expect(parseFuelNumber('0e-999'),0);
  });
}
