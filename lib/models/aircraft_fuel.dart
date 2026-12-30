import 'dart:math' as math;

import 'aircraft_registration.dart';
import 'planning_numbers.dart';

/// Pilot-controlled planning assumptions (manual or reference-assisted), not
/// certified or verified for the aircraft by the app. All volumes are US gallons.
class AircraftProfile {
  final String id, name, source;
  final AircraftRegistration? registration;
  final double ktas, gph, usableGal, taxiGal, extraClimbGal, otherGal, reserveMinutes;

  const AircraftProfile({
    required this.id, required this.name, required this.source, this.registration,
    required this.ktas, required this.gph, required this.usableGal,
    required this.taxiGal, required this.extraClimbGal,
    required this.otherGal, required this.reserveMinutes,
  });

  bool get valid => id.trim().isNotEmpty && name.trim().isNotEmpty &&
    name.length <= 80 && source.length <= 160 &&
    validCruiseTas(ktas) && validCruiseRate(gph) && positive(usableGal) &&
    nonnegative(taxiGal) && nonnegative(extraClimbGal) && nonnegative(otherGal) &&
    positive(reserveMinutes);

  Map<String, Object> toJson() => {
    'id': id, 'name': name, 'source': source, 'ktas': ktas, 'gph': gph,
    if (registration != null) 'registration': registration!.toJson(),
    'usableGal': usableGal, 'taxiGal': taxiGal, 'extraClimbGal': extraClimbGal,
    'otherGal': otherGal, 'reserveMinutes': reserveMinutes,
  };

  static AircraftProfile? fromJson(Object? raw) {
    if (raw is! Map) return null;
    try {
      final registration = AircraftRegistration.fromJson(raw['registration']);
      if (raw['registration'] != null && registration == null) return null;
      final p = AircraftProfile(
        registration: registration,
        id: raw['id'] as String, name: raw['name'] as String,
        source: raw['source'] as String,
        ktas: (raw['ktas'] as num).toDouble(), gph: (raw['gph'] as num).toDouble(),
        usableGal: (raw['usableGal'] as num).toDouble(),
        taxiGal: (raw['taxiGal'] as num).toDouble(),
        extraClimbGal: (raw['extraClimbGal'] as num).toDouble(),
        otherGal: (raw['otherGal'] as num).toDouble(),
        reserveMinutes: (raw['reserveMinutes'] as num).toDouble(),
      );
      return p.valid ? p : null;
    } catch (_) { return null; }
  }
}

/// Broad numeric guard only, not an aircraft operating limit. Avoid overflow,
/// unrepresentable summaries, nonfinite and negative input.
bool nonnegative(double? v) => v != null && v.isFinite && v >= 0 && v <= 1e9;
bool positive(double? v) => nonnegative(v) && v! > 0;
double? parseFuelNumber(String raw) {
  final v = parsePlanningNumber(raw);
  return nonnegative(v) ? v : null;
}

class AircraftBook {
  final List<AircraftProfile> profiles;
  final String? activeId;
  AircraftBook(Iterable<AircraftProfile> profiles, this.activeId)
      : profiles = List.unmodifiable(profiles);
  factory AircraftBook.empty() => AircraftBook([], null);

  AircraftProfile? get active {
    for (final p in profiles) {
      if (p.id == activeId) return p;
    }
    return null;
  }

  AircraftBook select(String? id) => AircraftBook(
    profiles, profiles.any((p) => p.id == id) ? id : null);
  AircraftBook save(AircraftProfile profile) {
    if (!profile.valid) throw const FormatException('Invalid aircraft profile');
    final found = profiles.any((p) => p.id == profile.id);
    return AircraftBook([
      for (final p in profiles) if (p.id == profile.id) profile else p,
      if (!found) profile,
    ], profile.id);
  }

  AircraftBook delete(String id) => AircraftBook(
    profiles.where((p) => p.id != id), activeId == id ? null : activeId);

  Map<String, Object?> toJson() => {
    'version': 1, 'profiles': profiles.map((p) => p.toJson()).toList(),
    'activeId': activeId,
  };

  /// Reject corrupted books instead of silently dropping profiles.
  static AircraftBook? fromJson(Object? raw) {
    if (raw is! Map || raw['version'] != 1 || raw['profiles'] is! List ||
        (raw['activeId'] != null && raw['activeId'] is! String)) return null;
    final entries = (raw['profiles'] as List).map(AircraftProfile.fromJson).toList();
    if (entries.any((p) => p == null)) return null;
    final profiles = entries.cast<AircraftProfile>();
    if (profiles.map((p) => p.id).toSet().length != profiles.length) return null;
    final activeId = raw['activeId'] as String?;
    if (activeId != null && !profiles.any((p) => p.id == activeId)) return null;
    return AircraftBook(profiles, activeId);
  }
}

// A bounded relative machine-noise band for a few additions/multiplications.
// At the existing 1e9 gal cap this stays below 0.000002 gal. Do not round
// estimates or suppress a real 0.001 gal deficit.
double _fuelDifference(double a, double b) {
  final difference = a - b;
  final noise = 8 * 2.220446049250313e-16 * math.max(a.abs(), b.abs());
  return difference.abs() <= noise ? 0.0 : difference;
}

class FuelPlan {
  final double cruiseGal, taxiGal, extraClimbGal, otherGal, reserveGal;
  final double expectedBurnGal, requiredGal, usableCapacityGal;
  final double? departureGal, estimatedRemainingGal, reserveMarginGal, cruiseEnduranceHours;
  const FuelPlan({
    required this.cruiseGal, required this.taxiGal, required this.extraClimbGal,
    required this.otherGal, required this.reserveGal, required this.expectedBurnGal,
    required this.requiredGal, required this.usableCapacityGal, this.departureGal,
    this.estimatedRemainingGal, this.reserveMarginGal, this.cruiseEnduranceHours,
  });
  bool get exceedsCapacity => _fuelDifference(requiredGal, usableCapacityGal) > 0;
  bool get shortfall => reserveMarginGal != null && reserveMarginGal! < 0;
}

/// Explicit additive allowances on a complete full-route cruise estimate.
/// Not a segmented climb/descent model, not a legal reserve calculation, not
/// a dispatch determination. Departure fuel is session-only usable fuel before
/// taxi, never presumed equal to tank capacity. Incomplete cruise = no plan.
FuelPlan? estimateFuelPlan({
  required AircraftProfile? profile, required double? cruiseFuelGal,
  required double? cruiseGph, required double? departureGal,
}) {
  if (profile == null || !profile.valid || !positive(cruiseFuelGal) ||
      !validCruiseRate(cruiseGph)) return null;
  final cruise = cruiseFuelGal!;
  final rate = cruiseGph!;
  final reserve = profile.reserveMinutes / 60 * rate;
  final burn = cruise + profile.taxiGal + profile.extraClimbGal + profile.otherGal;
  final required = burn + reserve;
  if (!positive(reserve) || !positive(burn) || !positive(required) ||
      required <= burn) return null;
  final validDeparture = nonnegative(departureGal) && departureGal! <= profile.usableGal;
  final departure = validDeparture ? departureGal : null;
  final margin = departure == null ? null : _fuelDifference(departure, required);
  final remaining = departure == null ? null : _fuelDifference(departure, burn);
  // Gross cruise-equivalent endurance of planned fuel after allowances;
  // includes the reserve, so it is not an allowable flight time.
  final afterAllowances = departure == null ? null :
      _fuelDifference(departure, profile.taxiGal + profile.extraClimbGal + profile.otherGal);
  final endurance = afterAllowances == null || afterAllowances < 0 ? null :
      afterAllowances / rate;
  return FuelPlan(
    cruiseGal: cruise, taxiGal: profile.taxiGal,
    extraClimbGal: profile.extraClimbGal, otherGal: profile.otherGal,
    reserveGal: reserve, expectedBurnGal: burn, requiredGal: required,
    usableCapacityGal: profile.usableGal, departureGal: departure,
    estimatedRemainingGal: remaining, reserveMarginGal: margin,
    cruiseEnduranceHours: nonnegative(endurance) ? endurance : null,
  );
}
