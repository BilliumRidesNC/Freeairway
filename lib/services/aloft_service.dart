import 'dart:convert';
import 'package:http/http.dart' as http;

const levels = [925, 850, 700, 600];
const fields = ['geopotential_height', 'wind_direction', 'wind_speed', 'temperature'];
typedef AloftRow = ({int pressure, int feet, int direction, double knots, double celsius});
typedef Profile = Map<DateTime, List<AloftRow>>;

Uri forecastUri(double lat, double lon) => Uri.https('api.open-meteo.com', '/v1/forecast', {
  'latitude': lat.toStringAsFixed(3),
  'longitude': lon.toStringAsFixed(3),
  'models': 'gfs_global',
  'timezone': 'GMT',
  'forecast_days': '2',
  'wind_speed_unit': 'kmh',
  'hourly': [for (final p in levels) for (final field in fields) '${field}_${p}hPa'].join(','),
});

Future<Profile> fetchAloft(double lat, double lon) async {
  final response = await http.get(forecastUri(lat, lon)).timeout(const Duration(seconds: 12));
  if (response.statusCode != 200) throw const FormatException();
  return parseAloft(jsonDecode(utf8.decode(response.bodyBytes)), DateTime.now().toUtc(), lat, lon);
}

Profile parseAloft(Map<String, dynamic> data, DateTime now, double lat, double lon) {
  final elevation = data['elevation'];
  final x = data['latitude'], y = data['longitude'];
  if (data['utc_offset_seconds'] != 0 || elevation is! num || !elevation.isFinite ||
      x is! num || y is! num || !(x - lat).abs().isFinite || !(y - lon).abs().isFinite ||
      (x - lat).abs() > .4 || (y - lon).abs() > .4) {
    throw const FormatException('Unexpected grid');
  }
  final hourly = data['hourly'] as Map;
  final units = data['hourly_units'] as Map;
  final times = hourly['time'] as List;
  final result = <DateTime, List<AloftRow>>{};
  for (var i = 0; i < times.length; i++) {
    final time = DateTime.parse('${times[i]}Z');
    if (time.isBefore(now) || time.isAfter(now.add(const Duration(hours: 12)))) continue;
    final rows = <AloftRow>[];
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
      if (height == null || height <= elevation || height > 6500 ||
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
