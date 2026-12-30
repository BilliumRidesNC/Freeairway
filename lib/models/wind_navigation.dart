import 'dart:math' as math;
import 'package:latlong2/latlong.dart';
import 'navigation.dart';
import 'planning_numbers.dart';

/// Manually entered, unverified wind FROM true north, in knots.
/// Blank wind is unknown, never assumed calm. Explicit zero knots permits
/// a blank direction. 360 degrees is normalized to 000.
class ManualWind {
  final double fromTrue, speedKt;
  const ManualWind._(this.fromTrue, this.speedKt);

  static ManualWind? parse(String direction, String speed) {
    final kt = parsePlanningNumber(speed);
    if (!validManualWindSpeed(kt) || kt == null) return null;
    if (kt == 0 && direction.trim().isEmpty) return const ManualWind._(0, 0);
    final from = parsePlanningNumber(direction);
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
      courseTrue >= 360 || ktas == null || !validCruiseTas(ktas) ||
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
  /// Departure values only. Time and fuel integrate the whole arc.
  final WindTriangle? triangle;
  final double? hours, cruiseFuelGal;
  final bool coLocated;
  const WindLegEstimate(this.triangle, this.hours, this.cruiseFuelGal, {this.coLocated = false});
}

bool _representableHours(double h) => h.isFinite && h >= 0 &&
    (h * 60).isFinite && h * 60 <= 9007199254740991;

// Integrate reciprocal groundspeed over spherical arc length. For latitude
// phi and initial course c, z(s) = sin(phi) cos(s) + cos(phi) cos(c) sin(s).
// cos(latitude) times the local east/north course components are the
// conserved axial angular momentum and dz/ds respectively.
double? _windHours(LatLng a, LatLng b, double distance, double course,
    double tas, ManualWind wind) {
  if (wind.speedKt == 0) return distance / tas;
  if (b.latitude.abs() == 90) return null;
  const rad = math.pi / 180;
  final phi = a.latitude * rad;
  final arc = distance / earthRadiusNm;
  final z = math.sin(phi);
  final north = math.cos(phi) * math.cos(course * rad);
  final east = math.cos(phi) * math.sin(course * rad);

  // Split at latitude extrema and equator crossings. Between cuts the
  // track angle is monotone and stays in one quadrant. Check both ends
  // of each interval, including the most restrictive course for strong wind.
  final cuts = <double>[0];
  final vertex = math.atan2(north, z);
  for (var i = -2; i <= 4; i++) {
    final s = vertex + i * math.pi / 2;
    if (s > 0 && s < arc) {
      if (i.isEven && east.abs() < 1e-12) return null;
      cuts.add(s);
    }
  }
  cuts.add(arc);

  var budget = 2048;
  double sample(double s) {
    if (--budget < 0) return double.nan;
    final y = north * math.cos(s) - z * math.sin(s);
    final track = (math.atan2(east, y) / rad + 360) % 360;
    final triangle = solveWindTriangle(track, tas, wind);
    return triangle == null ? double.nan : earthRadiusNm / triangle.groundSpeedKt;
  }

  // Adaptive Simpson quadrature in hours. Any unsupported sample or
  // exhausted refinement budget invalidates the whole leg.
  double integrate(double lo, double hi, double left, double mid, double right,
      double tolerance, int depth) {
    final center = (lo + hi) / 2;
    final q1 = sample((lo + center) / 2);
    final q3 = sample((center + hi) / 2);
    final coarse = (hi - lo) * (left + 4 * mid + right) / 6;
    final fine = (hi - lo) * (left + 4 * q1 + 2 * mid + 4 * q3 + right) / 12;
    if (!fine.isFinite || !coarse.isFinite) return double.nan;
    final delta = fine - coarse;
    if (delta.abs() <= 15 * (tolerance + 1e-10 * fine)) {
      return fine + delta / 15;
    }
    if (depth == 0) return double.nan;
    final first = integrate(lo, center, left, q1, mid, tolerance / 2, depth - 1);
    if (!first.isFinite) return double.nan;
    return first + integrate(center, hi, mid, q3, right, tolerance / 2, depth - 1);
  }

  var total = 0.0;
  for (var i = 1; i < cuts.length; i++) {
    final lo = cuts[i - 1], hi = cuts[i];
    total += integrate(lo, hi, sample(lo), sample((lo + hi) / 2), sample(hi),
        1e-10, 18);
    if (!total.isFinite) return null;
  }
  return total;
}

WindLegEstimate estimateWindLeg(LatLng a, LatLng b, double? ktas,
    double? gph, ManualWind? wind) {
  final distance = distNm(a,b);
  if (!distance.isFinite || distance < 0 || wind == null || !validCruiseTas(ktas)) {
    return const WindLegEstimate(null,null,null);
  }
  // Co-located fixes contribute zero rather than invalidating a real route.
  // There is no course, heading, or groundspeed for zero movement.
  if (distance == 0) {
    return WindLegEstimate(null, 0, validCruiseRate(gph) ? 0 : null, coLocated: true);
  }
  final course = initialTrueCourseDegrees(a, b);
  final triangle = solveWindTriangle(course, ktas, wind);
  if (triangle == null) return const WindLegEstimate(null,null,null);
  final hours = _windHours(a, b, distance, course!, ktas!, wind);
  if (hours == null) return const WindLegEstimate(null, null, null);
  if (!distance.isFinite || distance <= 0 || !_representableHours(hours) ||
      hours == 0) return WindLegEstimate(triangle,null,null);
  if (gph == null || !validCruiseRate(gph)) {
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
    if (leg.coLocated && h == 0) {
      if (f != 0) fuelValid = false;
      continue;
    }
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
  if (count==0 || !timeValid || hours<=0 || !_representableHours(hours)) {
    return const WindRouteTotals(null,null);
  }
  return WindRouteTotals(hours,fuelValid && fuel.isFinite ? fuel : null);
}
