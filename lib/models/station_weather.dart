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
