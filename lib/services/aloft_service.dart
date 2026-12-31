import 'dart:convert';
import 'package:http/http.dart' as http;

bool _coordinate(num lat, num lon) =>
    lat.isFinite && lon.isFinite && lat.abs() <= 90 && lon.abs() <= 180;

const levels = [925, 850, 700, 600];
const fields = ['geopotential_height', 'wind_direction', 'wind_speed', 'temperature'];
typedef AloftRow = ({int pressure, int feet, int direction, double knots, double celsius});
typedef Profile = Map<DateTime, List<AloftRow>>;

Uri forecastUri(double lat, double lon) {
  if (!_coordinate(lat, lon)) throw ArgumentError('Invalid forecast coordinates');
  return Uri.https('api.open-meteo.com', '/v1/forecast', {
    'latitude': lat.toStringAsFixed(3),
    'longitude': lon.toStringAsFixed(3),
    'models': 'gfs_global',
    'timezone': 'GMT',
    'forecast_days': '2',
    'temperature_unit': 'celsius',
    'timeformat': 'iso8601',
    'wind_speed_unit': 'kmh',
    'hourly': [for (final p in levels) for (final field in fields) '${field}_${p}hPa'].join(','),
  });
}

Future<Profile> fetchAloft(double lat, double lon) async {
  final response = await http.get(forecastUri(lat, lon)).timeout(const Duration(seconds: 12));
  if (response.statusCode != 200) throw const FormatException();
  return parseAloft(jsonDecode(utf8.decode(response.bodyBytes)), DateTime.now().toUtc(), lat, lon);
}

Profile parseAloft(Map<String, dynamic> data, DateTime now, double lat, double lon) {
  final elevation = data['elevation'];
  final x = data['latitude'], y = data['longitude'];
  if (!_coordinate(lat, lon) || x is! num || y is! num || !_coordinate(x, y) ||
      (x - lat).abs() > .4 || ((y - lon + 180) % 360 - 180).abs() > .4 ||
      data['utc_offset_seconds'] != 0 || elevation is! num || !elevation.isFinite ||
      elevation < -500 || elevation > 9000) {
    throw const FormatException('Unexpected grid');
  }
  final hourly = data['hourly'], units = data['hourly_units'];
  if (hourly is! Map || units is! Map || units['time'] != 'iso8601') {
    throw const FormatException('Expected hourly UTC series');
  }
  final times = hourly['time'];
  if (times is! List) throw const FormatException('Missing forecast hours');
  final result = <DateTime, List<AloftRow>>{};
  DateTime? prior;
  for (var i = 0; i < times.length; i++) {
    final stamp = times[i];
    final time = stamp is String ? DateTime.tryParse('${stamp}Z') : null;
    // Reject rollover dates, fractions, offsets and duplicate or reversed slots.
    if (time == null || time.minute != 0 ||
        time.toIso8601String().substring(0, 16) != stamp ||
        (prior != null && !time.isAfter(prior))) {
      throw const FormatException('Invalid forecast hour');
    }
    prior = time;
    if (time.isBefore(now) || time.isAfter(now.add(const Duration(hours: 12)))) continue;
    final rows = <AloftRow>[];
    double? priorHeight;
    for (final p in levels) {
      double? read(String field, String unit) {
        final key = '${field}_${p}hPa';
        final series = hourly[key];
        if (units[key] != unit || series is! List || series.length != times.length) return null;
        final v = series[i];
        return v is num && v.isFinite ? v.toDouble() : null;
      }
      final height = read('geopotential_height', 'm');
      final speed = read('wind_speed', 'km/h');
      final direction = read('wind_direction', '°');
      final temp = read('temperature', '°C');
      if (height == null || height > 6500 || height < -500) continue;
      if (priorHeight != null && height <= priorHeight) {
        // Never display a vertically inconsistent profile for this hour.
        rows.clear();
        break;
      }
      priorHeight = height;
      if (height <= elevation ||
          direction == null || direction < 0 || direction > 360 ||
          temp == null || temp < -100 || temp > 65 ||
          speed == null || speed < 0 || speed > 600) continue;
      rows.add((pressure: p, feet: (height / .3048).round(), direction: direction.round(),
        knots: speed / 1.852, celsius: temp));
    }
    if (rows.isNotEmpty) result[time] = rows;
  }
  if (result.isEmpty) throw const FormatException('No usable levels');
  return result;
}
