import 'dart:math' as math;
import 'package:latlong2/latlong.dart';
import 'planning_numbers.dart';

/// Existing spherical model, retained for compatibility with saved snapshots.
/// This is an estimate, not an ellipsoidal geodesic or a flown track.
const earthRadiusNm = 3440.065;

bool validPosition(LatLng p) =>
    p.latitude.isFinite && p.latitude.abs() <= 90 &&
    p.longitude.isFinite && p.longitude.abs() <= 180;

LatLng parseWaypointPosition(Object? lat, Object? lon) {
  if (lat is! num || lon is! num) {
    throw const FormatException('Missing or nonnumeric waypoint coordinates');
  }
  final point = LatLng(lat.toDouble(), lon.toDouble());
  if (!validPosition(point)) {
    throw const FormatException('Invalid waypoint coordinates');
  }
  return point;
}

/// NaN deliberately propagates through sums so a bad leg cannot be skipped.
double distNm(LatLng a, LatLng b) {
  if (!validPosition(a) || !validPosition(b)) return double.nan;
  if (a.latitude == b.latitude &&
      (a.latitude.abs() == 90 || (b.longitude - a.longitude).abs() == 360)) {
    return 0;
  }
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLon = (b.longitude - a.longitude) * math.pi / 180;
  final lat1 = a.latitude * math.pi / 180;
  final lat2 = b.latitude * math.pi / 180;
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dLon / 2), 2);
  // Near antipodes h can round to 1. Use the cross and dot products
  // there to preserve the small offset from a half-circumference.
  if (h > 0.99) {
    final east = math.cos(lat2) * math.sin(dLon);
    final north = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
    final dot = math.sin(lat1) * math.sin(lat2) +
        math.cos(lat1) * math.cos(lat2) * math.cos(dLon);
    return earthRadiusNm * math.atan2(math.sqrt(east * east + north * north), dot);
  }
  return 2 * earthRadiusNm * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
}

/// Initial great-circle true course, unrounded for wind calculations.
/// Coincident and antipodal points have no unique initial course.
double? initialTrueCourseDegrees(LatLng a, LatLng b) {
  // Exact polar departures have no longitude-independent north reference.
  if (!validPosition(a) || !validPosition(b) || a.latitude.abs() == 90) {
    return null;
  }
  final lat1 = a.latitude * math.pi / 180;
  final lat2 = b.latitude * math.pi / 180;
  final dLon = (b.longitude - a.longitude) * math.pi / 180;
  final y = math.sin(dLon) * math.cos(lat2);
  final x = math.cos(lat1) * math.sin(lat2) -
      math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
  if (x.abs() < 1e-12 && y.abs() < 1e-12) return null;
  final course = ((math.atan2(y, x) * 180 / math.pi) + 360) % 360;
  return course.isFinite ? course : null;
}

/// Preserve the existing whole-degree navigation display.
int? trueCourse(LatLng a, LatLng b) {
  final course = initialTrueCourseDegrees(a, b);
  return course == null ? null : course.round() % 360;
}

bool validPerformance(double? ktas, double? gph) =>
    validCruiseTas(ktas) && validCruiseRate(gph);

class StillAirEstimate {
  const StillAirEstimate({required this.hours, required this.cruiseFuelGal});

  final double hours;
  final double cruiseFuelGal;
}

/// Still-air cruise estimate. No winds, taxi, climb or reserves are included.
StillAirEstimate? estimateStillAir(double distanceNm, double? ktas, double? gph) {
  if (!distanceNm.isFinite || distanceNm < 0 || !validPerformance(ktas, gph)) {
    return null;
  }
  final hours = distanceNm / ktas!;
  final fuel = hours * gph!;
  final minutes = hours * 60;
  // Avoid unrepresentable numbers and integer overflow in time formatting.
  if (!hours.isFinite || !fuel.isFinite || !minutes.isFinite ||
      minutes > 9007199254740991 ||
      (distanceNm > 0 && (hours == 0 || fuel == 0))) {
    return null;
  }
  return StillAirEstimate(hours: hours, cruiseFuelGal: fuel);
}

String formatEte(double hours) {
  final rawMinutes = hours * 60;
  if (!rawMinutes.isFinite || hours < 0 || rawMinutes > 9007199254740991) return '—';
  if (hours > 0 && rawMinutes < 1) return '<1 min';
  final minutes = (hours * 60).round();
  return '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}';
}

String formatDistanceNm(double nm) =>
    !nm.isFinite || nm < 0 ? '—' : nm > 0 && nm < .1
        ? '<0.1 NM' : '${nm.toStringAsFixed(1)} NM';

String formatCruiseFuel(double gal) =>
    !gal.isFinite || gal < 0 ? '—' : gal > 0 && gal < .1
        ? '<0.1 gal' : '${gal.toStringAsFixed(1)} gal';

String formatGroundSpeed(double kt) =>
    !kt.isFinite || kt < 0 ? '—' : kt > 0 && kt < .1
        ? '<0.1 kt' : '${kt.toStringAsFixed(1)} kt';
