import 'dart:math' as math;
import 'package:latlong2/latlong.dart';
import '../models/navigation.dart';
import 'flight_weather_service.dart';

typedef StationPoint = ({String id, LatLng pos});

/// A damaged optional index must not prevent saved routes from loading.
/// Empty signals the explicit, limited loaded-region fallback.
List<StationPoint> weatherStationIndex(Object? data) {
  if (data is! Map) return const [];
  final stations = <StationPoint>[];
  for (final entry in data.entries) {
    final id = entry.key, coords = entry.value;
    if (id is! String || !isWeatherStation(id) || coords is! List ||
        coords.length != 2 || coords[0] is! num || coords[1] is! num) {
      return const [];
    }
    final p = LatLng((coords[0] as num).toDouble(), (coords[1] as num).toDouble());
    if (!validPosition(p)) return const [];
    stations.add((id:id, pos:p));
  }
  return stations;
}

const _rad = math.pi / 180;
double _wrap(double degrees) => (degrees + 180) % 360 - 180;
double _y(double lat) => math.log(math.tan(math.pi / 4 +
    lat.clamp(-85.05112878, 85.05112878) * _rad / 2));

/// Follow the straight Web Mercator legs shown on the map. Measure the
/// distance in nautical miles on the sphere, not in projected map units.
class _Leg {
  final LatLng a, b;
  final double dx, y, dy;
  _Leg(this.a, this.b) : dx = _wrap(b.longitude - a.longitude),
      y = _y(a.latitude), dy = _y(b.latitude) - _y(a.latitude);

  bool near(LatLng p, double width) {
    final pad = width / earthRadiusNm / _rad + 1e-10;
    if (p.latitude < math.min(a.latitude,b.latitude) - pad ||
        p.latitude > math.max(a.latitude,b.latitude) + pad) return false;
    final center = a.longitude + dx / 2;
    final lonPad = math.asin((math.sin(pad * _rad) /
        math.cos(p.latitude * _rad)).clamp(0.0, 1.0)) / _rad;
    if (_wrap(p.longitude - center).abs() > dx.abs()/2 + lonPad + 1e-9) return false;
    double distance(double t) => distNm(p, LatLng(
        (2 * math.atan(math.exp(y + dy*t)) - math.pi/2) / _rad,
        _wrap(a.longitude + dx*t)));
    if (distNm(p,a) <= width + 1e-8 || distNm(p,b) <= width + 1e-8) return true;
    // Restrict the search to the longitude band that can be within range.
    final offset = _wrap(p.longitude - center);
    var lo = dx == 0 ? 0.0 : math.max(0.0, .5 + offset/dx - lonPad/dx.abs());
    var hi = dx == 0 ? 1.0 : math.min(1.0, .5 + offset/dx + lonPad/dx.abs());
    for (var i=0; i<52; i++) {
      final x = (hi-lo)/3;
      final left = distance(lo+x), right = distance(hi-x);
      if (math.min(left, right) <= width) return true;
      if (left < right) {
        hi -= x;
      } else {
        lo += x;
      }
    }
    return distance((lo+hi)/2) <= width + 1e-8;
  }
}

List<String> corridorStations(List<LatLng> route, Iterable<StationPoint> stations) {
  final legs = [for (var i=1; i<route.length; i++) _Leg(route[i-1],route[i])];
  if (legs.isEmpty) return [];
  return {
    for (final s in stations)
      if (isWeatherStation(s.id) && legs.any((leg) => leg.near(s.pos,25))) s.id,
  }.toList()..sort();
}

/// Protected IDs never compete with viewport stations for the local budget.
List<String> weatherTargets({required Iterable<String> route, String? selected,
    required Iterable<String> corridor, required Iterable<StationPoint> local,
    required LatLng center, required bool Function(LatLng) visible, int limit=300}) {
  final ids = <String>{...route.where(isWeatherStation),
    if (selected != null && isWeatherStation(selected)) selected,
    ...corridor.where(isWeatherStation)};
  final ranked = [
    for (final s in local)
      if (!ids.contains(s.id) && isWeatherStation(s.id))
        (visible(s.pos) ? 0 : 1, distNm(center,s.pos), s.id),
  ]..sort((a,b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) :
      a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$3.compareTo(b.$3));
  final cap = ids.length + limit;
  for (final item in ranked) {
    if (ids.length >= cap) break;
    ids.add(item.$3);
  }
  return ids.toList();
}
