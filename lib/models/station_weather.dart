// Keep the same strict clock rules for live observations and persisted snapshots.
// DateTime.tryParse alone rolls malformed dates into the next month.
DateTime? observationTime(Object? input) {
  if (input is num && input.isFinite && input >= 0 && input < 253402300800 &&
      input == input.truncate()) {
    return DateTime.fromMillisecondsSinceEpoch(input.toInt() * 1000, isUtc: true);
  }
  if (input is! String) return null;
  final parts = RegExp(
      r'^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d)(?::(\d\d)(?:\.\d+)?)?(?:Z|[+-](\d\d):?(\d\d)) { current, cached, stale, unavailable, demo }

class StationWeather {
  final String stationId;
  final String? fltCat;
  final String? rawOb;
  final String? wind;
  final String? altimeter;
  final String? visibility;
  final String? ceiling;
  final DateTime? obsTime;
  final bool isDemo;
  final bool isCached;

  const StationWeather({
    required this.stationId,
    this.fltCat,
    this.rawOb,
    this.wind,
    this.altimeter,
    this.visibility,
    this.ceiling,
    this.obsTime,
    this.isDemo = false,
    this.isCached = false,
  });

  WxFreshness get freshness => freshnessAt(DateTime.now().toUtc());

  WxFreshness freshnessAt(DateTime now) {
    if (isDemo) return WxFreshness.demo;
    if (obsTime == null || (rawOb?.trim().isEmpty ?? true)) return WxFreshness.unavailable;
    final age = now.toUtc().difference(obsTime!);
    // Allow small clock-skew buffer (-5 min); reject far-future or >90m old
    if (age >= const Duration(minutes: -5) && age <= const Duration(minutes: 90)) {
      return isCached ? WxFreshness.cached : WxFreshness.current;
    }
    return WxFreshness.stale;
  }

  StationWeather asCached() => StationWeather(
        stationId: stationId, fltCat: fltCat, rawOb: rawOb,
        wind: wind, altimeter: altimeter, visibility: visibility,
        ceiling: ceiling, obsTime: obsTime, isDemo: isDemo, isCached: true,
      );

  String get obsLabel {
    if (obsTime == null) return 'NO TIME';
    final hh = obsTime!.toUtc().hour.toString().padLeft(2, '0');
    final mm = obsTime!.toUtc().minute.toString().padLeft(2, '0');
    return '${hh}${mm}Z';
  }

  Map<String, dynamic> toJson() => {
        'stationId': stationId,
        'fltCat': fltCat,
        'rawOb': rawOb,
        'wind': wind,
        'altimeter': altimeter,
        'visibility': visibility,
        'ceiling': ceiling,
        'obsTime': obsTime?.toUtc().toIso8601String(),
        'isDemo': isDemo,
        'isCached': isCached,
      };

  factory StationWeather.fromJson(Map<String, dynamic> j) => StationWeather(
        stationId: j['stationId'] as String,
        fltCat: j['fltCat'] as String?,
        rawOb: j['rawOb'] as String?,
        wind: j['wind'] as String?,
        altimeter: j['altimeter'] as String?,
        visibility: j['visibility'] as String?,
        ceiling: j['ceiling'] as String?,
        obsTime: observationTime(j['obsTime']),
        isDemo: (j['isDemo'] as bool?) ?? false,
        isCached: (j['isCached'] as bool?) ?? false,
      );
}
)
      .firstMatch(input);
  if (parts == null) return null;
  int field(int n) => int.parse(parts[n] ?? '0');
  final day = DateTime.utc(field(1), field(2), field(3));
  if (day.year != field(1) || day.month != field(2) || day.day != field(3) ||
      field(4) > 23 || field(5) > 59 || field(6) > 59 ||
      field(7) > 23 || field(8) > 59) return null;
  return DateTime.tryParse(input)?.toUtc();
}

enum WxFreshness { current, cached, stale, unavailable, demo }

class StationWeather {
  final String stationId;
  final String? fltCat;
  final String? rawOb;
  final String? wind;
  final String? altimeter;
  final String? visibility;
  final String? ceiling;
  final DateTime? obsTime;
  final bool isDemo;
  final bool isCached;

  const StationWeather({
    required this.stationId,
    this.fltCat,
    this.rawOb,
    this.wind,
    this.altimeter,
    this.visibility,
    this.ceiling,
    this.obsTime,
    this.isDemo = false,
    this.isCached = false,
  });

  WxFreshness get freshness => freshnessAt(DateTime.now().toUtc());

  WxFreshness freshnessAt(DateTime now) {
    if (isDemo) return WxFreshness.demo;
    if (obsTime == null || (rawOb?.trim().isEmpty ?? true)) return WxFreshness.unavailable;
    final age = now.toUtc().difference(obsTime!);
    // Allow small clock-skew buffer (-5 min); reject far-future or >90m old
    if (age >= const Duration(minutes: -5) && age <= const Duration(minutes: 90)) {
      return isCached ? WxFreshness.cached : WxFreshness.current;
    }
    return WxFreshness.stale;
  }

  StationWeather asCached() => StationWeather(
        stationId: stationId, fltCat: fltCat, rawOb: rawOb,
        wind: wind, altimeter: altimeter, visibility: visibility,
        ceiling: ceiling, obsTime: obsTime, isDemo: isDemo, isCached: true,
      );

  String get obsLabel {
    if (obsTime == null) return 'NO TIME';
    final hh = obsTime!.hour.toString().padLeft(2, '0');
    final mm = obsTime!.minute.toString().padLeft(2, '0');
    return '${hh}${mm}Z';
  }

  Map<String, dynamic> toJson() => {
        'stationId': stationId,
        'fltCat': fltCat,
        'rawOb': rawOb,
        'wind': wind,
        'altimeter': altimeter,
        'visibility': visibility,
        'ceiling': ceiling,
        'obsTime': obsTime?.toUtc().toIso8601String(),
        'isDemo': isDemo,
        'isCached': isCached,
      };

  factory StationWeather.fromJson(Map<String, dynamic> j) => StationWeather(
        stationId: j['stationId'] as String,
        fltCat: j['fltCat'] as String?,
        rawOb: j['rawOb'] as String?,
        wind: j['wind'] as String?,
        altimeter: j['altimeter'] as String?,
        visibility: j['visibility'] as String?,
        ceiling: j['ceiling'] as String?,
        obsTime: j['obsTime'] != null ? DateTime.tryParse(j['obsTime'] as String)?.toUtc() : null,
        isDemo: (j['isDemo'] as bool?) ?? false,
        isCached: (j['isCached'] as bool?) ?? false,
      );
}
