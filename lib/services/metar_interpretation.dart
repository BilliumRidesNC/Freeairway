import '../models/station_weather.dart';

int? _whole(Object? n, int limit) =>
    n is num && n.isFinite && n >= 0 && n <= limit && n == n.truncate()
        ? n.toInt() : null;

final _header = RegExp(
    r'^(?:(?:METAR|SPECI)\s+)?(?:COR\s+)?([A-Z]{4})\s+(\d{6})Z\s+(.+)$');
final _windGroup = RegExp(r'^(VRB|\d{3})(\d{2,3})(?:G(\d{2,3}))?KT$');
final _altGroup = RegExp(r'^(A|Q)(\d{4})$');
final _smGroup = RegExp(r'(?:^|\s)([MP]?)(?:(\d+) )?(\d+)(?:/(\d+))?SM(?=\s|$)');
final _skyGroup = RegExp(r'^(FEW|SCT|BKN|OVC|VV)(\d{3}|///)(?:CB|TCU|///)?$');

StationWeather parseMetar(String id, Map item) {
  final time = observationTime(item['obsTime']);
  final raw = item['rawOb'];
  if (time == null || raw is! String || item['icaoId'] != id) {
    throw const FormatException('Invalid METAR identity, text or observation time');
  }
  final body = raw.trim().replaceFirst(RegExp(r'=$'), '')
      .split(RegExp(r'\s+RMK\b')).first.replaceAll(RegExp(r'\s+'), ' ');
  final header = _header.firstMatch(body);
  String two(int value) => value.toString().padLeft(2, '0');
  final stamp = two(time.day) + two(time.hour) + two(time.minute);
  if (header == null || header[1] != id || header[2] != stamp ||
      RegExp(r'\bNIL\b').hasMatch(body)) {
    throw const FormatException('METAR header mismatch or NIL report');
  }
  final groups = header[3]!.split(' ');
  if (!groups.any(_windGroup.hasMatch) && !groups.any(_altGroup.hasMatch) &&
      !_smGroup.hasMatch(body) && !groups.any(_skyGroup.hasMatch)) {
    throw const FormatException('No recognizable METAR fields');
  }
  final sky = _ceiling(item, groups);
  final vis = _visibility(item['visib'], body);
  final category = _category(sky.feet, vis?.miles);
  return StationWeather(
    stationId: id, rawOb: raw, obsTime: time,
    wind: _wind(item, groups), altimeter: _altimeter(item['altim'], groups),
    visibility: vis?.label, ceiling: sky.label,
    // Verify the provider's category. Never invent a missing one.
    fltCat: category == item['fltCat'] ? category : null,
  );
}

// AWC GFA thresholds. Positive infinity represents a known absence of ceiling.
String? _category(num? feet, double? miles) {
  if (feet == null || miles == null) return null;
  if (feet < 500 || miles < 1) return 'LIFR';
  if (feet < 1000 || miles < 3) return 'IFR';
  if (feet <= 3000 || miles <= 5) return 'MVFR';
  return 'VFR';
}

String? _wind(Map item, List<String> groups) {
  final speed = _whole(item['wspd'], 999);
  final gust = _whole(item['wgst'], 999);
  final dir = item['wdir'];
  final degrees = _whole(dir, 360);
  final matches = groups.where(_windGroup.hasMatch);
  if (speed == null || matches.length != 1 ||
      (item['wgst'] != null && (gust == null || gust <= speed))) return null;
  final group = _windGroup.firstMatch(matches.single)!;
  if (int.parse(group[2]!) != speed || int.tryParse(group[3] ?? '') != gust) {
    return null;
  }
  if (speed == 0) {
    return matches.single == '00000KT' && (degrees == 0 || dir == null)
        ? 'Calm' : null;
  }
  if (dir == 'VRB') {
    if (group[1] != 'VRB') return null;
  } else if (degrees == null || degrees == 0 || int.tryParse(group[1]!) != degrees) {
    return null;
  }
  final direction = dir == 'VRB' ? 'VRB' : '$degrees°';
  return '$direction at $speed${gust == null ? "" : "G$gust"} kt';
}

String? _altimeter(Object? hpa, List<String> groups) {
  if (hpa is! num || !hpa.isFinite || hpa < 800 || hpa > 1100) return null;
  const hpaPerInch = 33.86389;
  final codes = groups.where(_altGroup.hasMatch);
  if (codes.length != 1) return null;
  final code = codes.single;
  final value = int.parse(code.substring(1));
  final inches = hpa / hpaPerInch;
  if (code.startsWith('A')) {
    // AWC hPa can be rounded to tenths. Keep the original hundredths.
    if ((value / 100 - inches).abs() > 0.005) return null;
    return '${(value / 100).toStringAsFixed(2)} inHg';
  }
  if ((value - hpa).abs() >= 1) return null;
  return '${inches.toStringAsFixed(2)} inHg';
}

typedef _Vis = ({double miles, String label});

_Vis? _visibility(Object? field, String body) {
  final text = field.toString();
  if (!RegExp(r'^\d+(?:\.\d+)?\+?$').hasMatch(text)) return null;
  final value = double.tryParse(text.replaceFirst('+', ''));
  if (value == null || !value.isFinite || value > 999) return null;
  final matches = _smGroup.allMatches(body);
  if (matches.length != 1) return null;
  final group = matches.single;
  final numerator = double.parse(group[3]!);
  final denominator = double.parse(group[4] ?? '1');
  if (denominator == 0 || (group[2] != null && group[4] == null)) return null;
  final miles = double.parse(group[2] ?? '0') + numerator / denominator;
  if (!miles.isFinite || (miles - value).abs() > 0.005) return null;
  final bound = group[1];
  if (bound == 'M') {
    if (miles <= 0 || miles > 1 || text.endsWith('+')) return null;
    return (miles: 0.0, label: '<$text SM');
  }
  if (bound == 'P' || text.endsWith('+')) {
    if (miles <= 5) return null;
    return (miles: miles, label: bound == 'P' ? '>$miles SM' : '$text SM');
  }
  return (miles: miles, label: '$text SM');
}

typedef _Sky = ({num? feet, String? label});

_Sky _ceiling(Map item, List<String> groups) {
  const unknown = (feet: null, label: 'Unknown cloud layer');
  const noBase = (feet: null, label: 'Unknown ceiling base');
  const clears = {'CLR', 'SKC', 'NSC', 'NCD'};
  const ceilings = {'BKN', 'OVC', 'VV'};
  final layers = item['clouds'];
  final vv = _whole(item['vertVis'], 99900);
  if (item['vertVis'] != null && vv == null) return noBase;
  if (layers != null && layers is! List) return unknown;

  // Cross-check before RMK only. Missing/unknown lower layers must not
  // become a definitive higher ceiling or a statement of clear skies.
  final encoded = <String>{};
  final decoded = <String>{};
  int? lowest;
  String? kind;
  for (final group in groups) {
    if (clears.contains(group)) {
      encoded.add(group);
      continue;
    }
    final match = _skyGroup.firstMatch(group);
    if (match == null) {
      if (RegExp(r'^(FEW|SCT|BKN|OVC|VV|///)').hasMatch(group)) return unknown;
      continue;
    }
    final hundreds = int.tryParse(match[2]!);
    if (hundreds == null) return noBase;
    encoded.add('${match[1]} ${hundreds * 100}');
  }
  final rows = <dynamic>[if (layers is List) ...layers];
  if (vv != null) rows.add({'cover': 'VV', 'base': vv});
  for (final layer in rows) {
    if (layer is! Map) return unknown;
    final cover = layer['cover'];
    if (clears.contains(cover)) {
      decoded.add(cover as String);
      continue;
    }
    if (cover != 'FEW' && cover != 'SCT' && !ceilings.contains(cover)) {
      return unknown;
    }
    final base = cover == 'VV' && layer['base'] == null
        ? vv : _whole(layer['base'], 99900);
    if (base == null) return noBase;
    decoded.add('$cover $base');
    if (ceilings.contains(cover) && (lowest == null || base < lowest)) {
      lowest = base;
      kind = cover as String;
    }
  }
  if (decoded.isEmpty || encoded.length != decoded.length ||
      !encoded.containsAll(decoded) ||
      (decoded.length > 1 && decoded.any(clears.contains))) return unknown;
  if (lowest != null) return (feet: lowest, label: '$kind $lowest ft');
  return (feet: double.infinity, label: 'None (${decoded.first})');
}

bool isCorrection(StationWeather wx) =>
    RegExp(r'^(?:(?:METAR|SPECI)\s+)?(?:COR\s+|[A-Z]{4}\s+\d{6}Z\s+COR\b)')
        .hasMatch(wx.rawOb!.trim());

bool sameObservation(StationWeather a, StationWeather b) =>
    a.rawOb == b.rawOb && a.fltCat == b.fltCat && a.ceiling == b.ceiling &&
    a.visibility == b.visibility && a.wind == b.wind && a.altimeter == b.altimeter;
