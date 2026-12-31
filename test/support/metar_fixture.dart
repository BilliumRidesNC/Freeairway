// Build a timestamped synthetic METAR so store tests exercise the live parser.
Map<String, Object> fixtureMetar(String id, DateTime time, {String category = 'VFR'}) {
  final utc = time.toUtc();
  final stamp = [utc.day, utc.hour, utc.minute]
      .map((value) => value.toString().padLeft(2, '0')).join();
  final sky = category == 'IFR' ? 'OVC008' : 'CLR';
  return {
    'icaoId': id,
    'obsTime': utc.toIso8601String(),
    'rawOb': 'METAR $id ${stamp}Z 27012KT 10SM $sky 02/M01 A2992 RMK SYNTHETIC',
    'fltCat': category,
    'visib': '10+',
    'wdir': 270,
    'wspd': 12,
    'altim': 1013.2,
    'clouds': [
      if (category == 'IFR') {'cover': 'OVC', 'base': 800}
      else {'cover': 'CLR'},
    ],
  };
}
