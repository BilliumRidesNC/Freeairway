import 'dart:math' as math;

enum AirportType {
  publicPaved('Public-use paved'),
  publicUnpaved('Public-use unpaved'),
  privateUse('Private-use airports'),
  heliport('Heliports'),
  seaplane('Seaplane bases'),
  military('Military airfields'),
  unknown('Other / unclassified');

  const AirportType(this.label);
  final String label;

  static AirportType parse(Object? value) => values.firstWhere(
    (type) => type.name == value, orElse: () => unknown);
}

/// Marker visibility only; never filters the navigation/search catalog.
class AirportVisibility {
  final Set<AirportType> types;
  final bool smartLabels;

  AirportVisibility(Iterable<AirportType> types, {this.smartLabels = true})
      : types = Set.unmodifiable(types);

  factory AirportVisibility.defaults() =>
      AirportVisibility({AirportType.publicPaved, AirportType.unknown});

  factory AirportVisibility.fromJson(Object? json) {
    if (json is! Map || json['types'] is! List || json['smartLabels'] is! bool) {
      return AirportVisibility.defaults();
    }
    final names = json['types'] as List;
    if (names.any((name) => !AirportType.values.any((type) => type.name == name))) {
      return AirportVisibility.defaults();
    }
    return AirportVisibility(
      AirportType.values.where((type) => names.contains(type.name)),
      smartLabels: json['smartLabels'] as bool,
    );
  }

  Map<String, Object> toJson() => {
    'types': types.map((type) => type.name).toList(),
    'smartLabels': smartLabels,
  };

  bool shows({required AirportType type, required bool isVor,
      required bool protected, required bool routeOnly}) =>
      protected || (!routeOnly && (isVor || types.contains(type)));
}

class LabelCandidate {
  final String id;
  final double lat, lon;
  final bool protected;
  final int priority;
  const LabelCandidate(this.id, this.lat, this.lon,
      {this.protected = false, this.priority = 0});
}

/// Greedy label spacing in Web Mercator world pixels, stable across map pans.
/// Protected route/selected labels are never removed, even when they overlap.
/// Other markers retain their symbols; this only suppresses overlapping text.
Set<String> visibleLabelIds(Iterable<LabelCandidate> candidates,
    {required double zoom, required bool smart}) {
  if (!smart) return candidates.map((item) => item.id).toSet();
  final ordered = candidates.toList()..sort((a, b) {
    if (a.protected != b.protected) return a.protected ? -1 : 1;
    final priority = b.priority.compareTo(a.priority);
    return priority != 0 ? priority : a.id.compareTo(b.id);
  });
  final width = zoom < 8 ? 104.0 : 72.0;
  final height = zoom < 8 ? 40.0 : 26.0;
  final world = 256 * math.pow(2, zoom.clamp(0, 24)).toDouble();
  final cells = <(int, int), List<(double, double)>>{};
  final visible = <String>{};
  for (final item in ordered) {
    final latitude = item.lat.clamp(-85.05112878, 85.05112878) * math.pi / 180;
    final x = (item.lon + 180) / 360 * world;
    final y = (1 - math.log(math.tan(latitude) + 1 / math.cos(latitude)) / math.pi) / 2 * world;
    final gx = (x / width).floor(), gy = (y / height).floor();
    var overlaps = false;
    for (var dx = -1; dx <= 1; dx++) {
      for (var dy = -1; dy <= 1; dy++) {
        final nearby = cells[(gx + dx, gy + dy)];
        if (nearby != null && nearby.any((p) =>
            (p.$1 - x).abs() < width && (p.$2 - y).abs() < height)) {
          overlaps = true;
        }
      }
    }
    if (item.protected || !overlaps) {
      visible.add(item.id);
      cells.putIfAbsent((gx, gy), () => []).add((x, y));
    }
  }
  return visible;
}
