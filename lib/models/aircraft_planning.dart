import 'dart:convert';

import 'aircraft_fuel.dart';
import 'planning_numbers.dart';

/// The aircraft identity, profile and cruise settings must be stored as one
/// record. An imported mismatch cannot prove that the pilot made an override.
enum CruiseOrigin { custom, profileDefaults, navlogOverride, reviewRequired }

class AircraftPlanning {
  final AircraftBook book;
  final double? ktas, gph;
  final CruiseOrigin origin;

  const AircraftPlanning._(this.book, this.ktas, this.gph, this.origin);
  factory AircraftPlanning.empty() =>
      AircraftPlanning._(AircraftBook.empty(), null, null, CruiseOrigin.custom);

  bool get needsReview => origin == CruiseOrigin.reviewRequired;
  double? get effectiveKtas => needsReview ? null : ktas;
  double? get effectiveGph => needsReview ? null : gph;

  static double? _tas(Object? v) =>
      v is num && validCruiseTas(v.toDouble()) ? v.toDouble() : null;
  static double? _rate(Object? v) =>
      v is num && validCruiseRate(v.toDouble()) ? v.toDouble() : null;

  static AircraftPlanning imported(AircraftBook book, Object? ktas, Object? gph) {
    final tas = _tas(ktas), rate = _rate(gph);
    final active = book.active;
    final source = active == null
        ? (tas == null && rate == null ? CruiseOrigin.custom : CruiseOrigin.reviewRequired)
        : tas == active.ktas && rate == active.gph
            ? CruiseOrigin.profileDefaults : CruiseOrigin.reviewRequired;
    return AircraftPlanning._(book, tas, rate, source);
  }

  AircraftPlanning useBook(AircraftBook next) {
    final aircraft = next.active;
    if (aircraft != null) {
      return AircraftPlanning._(next, aircraft.ktas, aircraft.gph,
          CruiseOrigin.profileDefaults);
    }
    return AircraftPlanning._(next, ktas, gph,
        needsReview ? CruiseOrigin.reviewRequired : CruiseOrigin.custom);
  }

  /// A syntactically valid prefix is still a draft, even after a restart.
  /// Only the confirmation action can make an edit effective.
  AircraftPlanning edit(double? tas, double? rate) => AircraftPlanning._(
      book, _tas(tas), _rate(rate), CruiseOrigin.reviewRequired);

  AircraftPlanning confirmReview() {
    if (!needsReview || !validCruiseTas(ktas) || !validCruiseRate(gph)) return this;
    return AircraftPlanning._(book, ktas, gph,
        book.active == null ? CruiseOrigin.custom : CruiseOrigin.navlogOverride);
  }

  Map<String, Object?> toJson() => {
    'version': 2, 'book': book.toJson(), 'ktas': ktas, 'gph': gph,
    'origin': origin.name,
  };

  static AircraftPlanning? fromJson(Object? raw) {
    if (raw is! Map || (raw['version'] != 1 && raw['version'] != 2) ||
        !raw.containsKey('ktas') || !raw.containsKey('gph')) return null;
    final book = AircraftBook.fromJson(raw['book']);
    final tas = _tas(raw['ktas']), rate = _rate(raw['gph']);
    if (book == null || (raw['ktas'] != null && tas == null) ||
        (raw['gph'] != null && rate == null)) return null;
    final origins = CruiseOrigin.values.where((v) => v.name == raw['origin']);
    if (origins.length != 1) return null;
    final origin = origins.single, active = book.active;
    if (origin == CruiseOrigin.profileDefaults &&
        (active == null || tas != active.ktas || rate != active.gph)) return null;
    if (origin == CruiseOrigin.navlogOverride && active == null) return null;
    if (origin == CruiseOrigin.custom && active != null) return null;
    // v1 autosaved each keystroke as custom/override. Preserve the values,
    // but require one review because explicit confirmation cannot be proven.
    final manual = origin == CruiseOrigin.navlogOverride || origin == CruiseOrigin.custom;
    if (manual && (tas != null || rate != null) &&
        (raw['version'] == 1 || tas == null || rate == null)) {
      return AircraftPlanning._(book, tas, rate, CruiseOrigin.reviewRequired);
    }
    return AircraftPlanning._(book, tas, rate, origin);
  }
}

/// One authoritative preference and one ordered write queue. Never rewrite
/// legacy keys; if a read fails, the caller locks editing instead of replacing
/// potentially recoverable data. A failed write leaves the prior full record.
class AircraftPlanningStore {
  static const key = 'freeairway_aircraft_planning_v1';
  static const legacyBookKey = 'freeairway_aircraft_book_v1';
  static const legacyCruiseKey = 'freeairway_cruise_settings_v2';
  static const legacyTasKey = 'freeairway_ktas_v1';
  static const legacyGphKey = 'freeairway_gph_v1';

  final Future<String?> Function(String) readString;
  final Future<double?> Function(String) readDouble;
  final Future<void> Function(String, String) writeString;
  Future<void> _queue = Future<void>.value();
  bool _loaded = false;

  AircraftPlanningStore(this.readString, this.readDouble, this.writeString);

  Future<({AircraftPlanning state, bool migrated})> load() async {
    _loaded = false;
    final current = await readString(key);
    if (current != null) {
      final raw = jsonDecode(current);
      final state = AircraftPlanning.fromJson(raw);
      if (state == null) throw const FormatException('Invalid aircraft planning record');
      _loaded = true;
      return (state: state, migrated: raw['version'] == 1);
    }
    final legacyBook = await readString(legacyBookKey);
    final book = legacyBook == null ? AircraftBook.empty()
        : AircraftBook.fromJson(jsonDecode(legacyBook));
    if (book == null) throw const FormatException('Invalid legacy aircraft book');

    Object? tas, rate;
    // A missing v2 record may use old numeric preferences; an unreadable or
    // malformed v2 record must never silently substitute an older revision.
    final legacy = await readString(legacyCruiseKey);
    if (legacy == null) {
      tas = await readDouble(legacyTasKey);
      rate = await readDouble(legacyGphKey);
    } else {
      try {
        final parsed = jsonDecode(legacy);
        if (parsed is Map) {
          tas = parsed['ktas'];
          rate = parsed['gph'];
        }
      } on FormatException {
        // Preserve the original legacy record; require new inputs.
      }
    }
    _loaded = true;
    return (state: AircraftPlanning.imported(book, tas, rate), migrated: true);
  }

  Future<bool> save(AircraftPlanning state) {
    if (!_loaded) return Future.value(false);
    final raw = jsonEncode(state.toJson());
    final result = _queue.then((_) async {
      try {
        await writeString(key, raw);
        return true;
      } catch (_) {
        return false;
      }
    });
    _queue = result.then<void>((_) {});
    return result;
  }
}
