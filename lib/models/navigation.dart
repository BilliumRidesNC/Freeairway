import 'dart:math' as math;
import 'package:latlong2/latlong.dart';

/// Existing spherical model, retained for compatibility with saved snapshots.
/// This is an estimate, not an ellipsoidal geodesic or a flown track.
const earthRadiusNm = 3440.065;

double distNm(LatLng a, LatLng b) {
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLon = (b.longitude - a.longitude) * math.pi / 180;
  final lat1 = a.latitude * math.pi / 180;
  final lat2 = b.latitude * math.pi / 180;
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dLon / 2), 2);
  // Roundoff near antipodes can take h slightly outside [0, 1].
  return 2 * earthRadiusNm * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
}

/// Initial great-circle true course, unrounded for wind calculations.
/// Coincident and antipodal points have no unique initial course.
double? initialTrueCourseDegrees(LatLng a, LatLng b) {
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
    ktas != null && ktas.isFinite && ktas > 0 &&
    gph != null && gph.isFinite && gph > 0;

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
  final minutes = (hours * 60).round();
  return '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}';
}
