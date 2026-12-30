import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/models/wind_navigation.dart';
import 'package:latlong2/latlong.dart';

ManualWind wind(num from, num knots) =>
    ManualWind.parse(from.toString(),knots.toString())!;

void main() {
  test('blank, malformed, negative and nonfinite winds never become calm', () {
    for (final pair in [('', ''), ('090',''), ('','12'), ('VRB','12'),
      ('361','12'), ('-1','12'), ('90','-12'), ('90','NaN'),
      ('Infinity','10'), ('90','Infinity'), ('bad','0')]) {
      expect(ManualWind.parse(pair.$1,pair.$2),isNull,reason:pair.toString());
    }
    expect(ManualWind.parse('','0')!.speedKt,0);
    expect(ManualWind.parse('360','12')!.fromTrue,0);
    expect(ManualWind.parse(' 90.5 ',' 12.25 ')!.speedKt,12.25);
  });

  test('FAA PHAK chapter 16: eastbound 120 kt headwind/tailwind/calm', () {
    // FAA Figure 16-13, 120 KTAS and 20 kt winds on a 090° course.
    for (final example in [(90,20,100),(270,20,140),(0,0,120)]) {
      final result=solveWindTriangle(90,120,wind(example.$1,example.$2))!;
      expect(result.trueHeading,closeTo(90,1e-10));
      expect(result.correctionDegrees,closeTo(0,1e-10));
      expect(result.groundSpeedKt,closeTo(example.$3,1e-10));
    }
  });

  test('independent east/north ground-vector quadratic reference cases', () {
    // Generated independently by solving |g*t - w|² = TAS² for g using
    // east/north unit vectors, then atan2 of the resulting air vector.
    // course, TAS, wind FROM true, speed, heading, correction, GS.
    const fixtures=[
      (90.0,120.0,0.0,20.0,80.405931773140,-9.594068226860,118.321595661992),
      (90.0,120.0,180.0,20.0,99.594068226860,9.594068226860,118.321595661992),
      (12.34,101.5,315.0,27.25,359.276896874973,-13.063103125027,84.167818652715),
      (358.7,93.0,30.0,18.0,4.470962930095,5.770962930095,77.148398051727),
      (270.0,80.0,110.0,75.0,251.298131256446,-18.701868743554,146.252932176236),
      (145.2,127.8,225.4,43.7,164.891214980660,19.691214980660,112.888384566987),
      (0.0,100.0,180.0,140.0,0.0,0.0,240.0),
      (213.9,107.5,210.4,60.1,211.944092679909,-1.955907320091,47.449467870589),
    ];
    for (final x in fixtures) {
      final result=solveWindTriangle(x.$1,x.$2,wind(x.$3,x.$4))!;
      expect(result.trueHeading,closeTo(x.$5,1e-9));
      expect(result.correctionDegrees,closeTo(x.$6,1e-9));
      expect(result.groundSpeedKt,closeTo(x.$7,1e-9));
    }
  });

  test('reject excessive or tangent crosswind and no forward speed', () {
    expect(solveWindTriangle(90,100,wind(0,100)),isNull);
    expect(solveWindTriangle(90,100,wind(180,101)),isNull);
    expect(solveWindTriangle(90,100,wind(90,100)),isNull);
    expect(solveWindTriangle(90,100,wind(90,101)),isNull);
    expect(solveWindTriangle(90,0,wind(90,10)),isNull);
    expect(solveWindTriangle(null,100,wind(90,10)),isNull);
    expect(solveWindTriangle(double.nan,100,wind(90,10)),isNull);
    expect(solveWindTriangle(90,double.infinity,wind(90,10)),isNull);
    expect(solveWindTriangle(90,100,null),isNull);
    expect(solveWindTriangle(360,100,wind(90,10)),isNull);
  });

  test('initial heading uses unrounded course and fuel uses integrated time', () {
    const a=LatLng(35,-80),b=LatLng(36,-79);
    final exact=initialTrueCourseDegrees(a,b)!;
    final result=estimateWindLeg(a,b,101.5,5.25,wind(90,20));
    final reference=solveWindTriangle(exact,101.5,wind(90,20))!;
    expect(exact, isNot(equals(trueCourse(a,b))));
    expect(result.triangle!.trueHeading,closeTo(reference.trueHeading,1e-12));
    // Independent PROJ midpoint reference, not departure GS held constant.
    expect(result.hours,closeTo(0.882974670905,1e-8));
    expect(result.cruiseFuelGal,closeTo(result.hours!*5.25,1e-12));
    final calm=estimateWindLeg(a,b,101.5,5.25,wind(0,0));
    final still=estimateStillAir(distNm(a,b),101.5,5.25)!;
    expect(calm.hours,still.hours);
    expect(calm.cruiseFuelGal,still.cruiseFuelGal);
  });

  test('no heading for coincident or antipodal points, no overflow estimates', () {
    const a=LatLng(0,0), b=LatLng(0,1);
    expect(estimateWindLeg(a,a,100,5,wind(0,0)).triangle,isNull);
    expect(estimateWindLeg(a,const LatLng(0,180),100,5,wind(0,0)).triangle,isNull);
    expect(estimateWindLeg(a,b,1e-20,5,wind(0,0)).hours,isNull);
    final badFuel=estimateWindLeg(a,b,1,1e308,wind(0,0));
    expect(badFuel.hours,isNotNull);
    expect(badFuel.cruiseFuelGal,isNull);
  });

  test('route totals sum each unrounded leg, no partial estimates', () {
    const a=LatLng(0,0), b=LatLng(0,1), c=LatLng(1,1);
    final manual=wind(90,20);
    final x=estimateWindLeg(a,b,100,5,manual);
    final y=estimateWindLeg(b,c,100,5,manual);
    final total=sumWindLegs([x,y]);
    expect(total.hours,closeTo(x.hours!+y.hours!,1e-12));
    expect(total.cruiseFuelGal,closeTo(x.cruiseFuelGal!+y.cruiseFuelGal!,1e-12));
    final missingFuel=estimateWindLeg(b,c,100,null,manual);
    expect(missingFuel.triangle,isNotNull);
    expect(sumWindLegs([x,missingFuel]).hours,isNotNull);
    expect(sumWindLegs([x,missingFuel]).cruiseFuelGal,isNull);
    final unsolvable=estimateWindLeg(a,b,100,5,wind(90,100));
    expect(sumWindLegs([x,unsolvable]).hours,isNull);
    expect(sumWindLegs([x,unsolvable]).cruiseFuelGal,isNull);
    expect(sumWindLegs([]).hours,isNull);
  });
}
