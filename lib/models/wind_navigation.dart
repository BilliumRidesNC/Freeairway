import 'dart:math' as math;
import 'package:latlong2/latlong.dart';
import 'navigation.dart';

/// Manually entered, unverified wind FROM true north, in knots.
/// Blank wind is unknown, never assumed calm. Explicit zero knots permits
/// a blank direction. 360 degrees is normalized to 000.
class ManualWind {
  final double fromTrue, speedKt;
  const ManualWind._(this.fromTrue, this.speedKt);

  // An underflowed nonzero mantissa is not an explicit zero.
  static double? _number(String input) {
    final value = double.tryParse(input.trim());
    if (value == 0 && RegExp(r'[1-9]').hasMatch(input.split(RegExp('[eE]')).first)) {
      return null;
    }
    return value;
  }

  static ManualWind? parse(String direction, String speed) {
    final kt = _number(speed);
    if (kt == null || !kt.isFinite || kt < 0) return null;
    if (kt == 0 && direction.trim().isEmpty) return const ManualWind._(0, 0);
    final from = _number(direction);
    if (from == null || !from.isFinite || from < 0 || from > 360) return null;
    return ManualWind._(from % 360, kt);
  }
}

class WindTriangle {
  final double trueHeading, correctionDegrees, groundSpeedKt;
  const WindTriangle(this.trueHeading, this.correctionDegrees, this.groundSpeedKt);
}

/// Constant wind, TAS and initial true course. Select the forward-pointing
/// solution. No magnetic variation, gust, along-route wind interpolation,
/// terrain, or actual flown-track model. Degenerate/tangent solutions fail
/// closed, including crosswind at TAS and effectively zero forward speed.
WindTriangle? solveWindTriangle(double? courseTrue, double? ktas, ManualWind? wind) {
  if (courseTrue == null || !courseTrue.isFinite || courseTrue < 0 ||
      courseTrue >= 360 || ktas == null || !ktas.isFinite || ktas <= 0 ||
      wind == null) return null;
  if (wind.speedKt == 0) return WindTriangle(courseTrue, 0, ktas);

  final relative = (wind.fromTrue - courseTrue) * math.pi / 180;
  final ratio = (wind.speedKt * math.sin(relative)) / ktas;
  // No forward-pointing solution at or past tangent, with a small numerical
  // tolerance to avoid accepting floating-point noise as a solution.
  if (!ratio.isFinite || ratio.abs() >= 1 - 1e-12) return null;
  final correction = math.asin(ratio) * 180 / math.pi;
  final groundSpeed = ktas * math.sqrt((1-ratio)*(1+ratio)) -
      wind.speedKt * math.cos(relative);
  if (!groundSpeed.isFinite ||
      groundSpeed <= math.max(ktas, wind.speedKt) * 1e-12) return null;
  final heading = (courseTrue + correction + 360) % 360;
  return WindTriangle(heading, correction, groundSpeed);
}

class WindLegEstimate {
  final WindTriangle? triangle;
  final double? hours, cruiseFuelGal;
  const WindLegEstimate(this.triangle, this.hours, this.cruiseFuelGal);
}

bool _representableHours(double h) => h.isFinite && h >= 0 &&
    (h * 60).isFinite && h * 60 <= 9007199254740991;

WindLegEstimate estimateWindLeg(LatLng a, LatLng b, double? ktas,
    double? gph, ManualWind? wind) {
  final triangle = solveWindTriangle(initialTrueCourseDegrees(a,b), ktas, wind);
  if (triangle == null) return const WindLegEstimate(null,null,null);
  final distance = distNm(a,b);
  final hours = distance / triangle.groundSpeedKt;
  if (!distance.isFinite || distance <= 0 || !_representableHours(hours) ||
      hours == 0) return WindLegEstimate(triangle,null,null);
  if (gph == null || !gph.isFinite || gph <= 0) {
    return WindLegEstimate(triangle,hours,null);
  }
  final fuel = hours*gph;
  return WindLegEstimate(triangle,hours,fuel.isFinite && fuel>0 ? fuel : null);
}

class WindRouteTotals {
  final double? hours, cruiseFuelGal;
  const WindRouteTotals(this.hours,this.cruiseFuelGal);
}

/// A missing/unsolvable leg invalidates the corresponding entire route total.
/// Never substitute still-air estimates or display a partial sum as a total.
WindRouteTotals sumWindLegs(Iterable<WindLegEstimate> legs) {
  var hours=0.0, fuel=0.0, count=0;
  var timeValid=true, fuelValid=true;
  for (final leg in legs) {
    count++;
    final h=leg.hours, f=leg.cruiseFuelGal;
    if (h==null || !_representableHours(h) || h<=0) {
      timeValid=false;
    } else {
      hours+=h;
    }
    if (f==null || !f.isFinite || f<=0) {
      fuelValid=false;
    } else {
      fuel+=f;
    }
  }
  if (count==0 || !timeValid || !_representableHours(hours)) {
    return const WindRouteTotals(null,null);
  }
  return WindRouteTotals(hours,fuelValid && fuel.isFinite ? fuel : null);
}
