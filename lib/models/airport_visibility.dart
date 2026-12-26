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

/// World coordinates keep density independent of pan position. Project and
/// sort once per filter/selection change, then reuse across zoom levels.
class MarkerIndex {
  final List<({LabelCandidate item, double x, double y})> _points;

  MarkerIndex(Iterable<LabelCandidate> candidates)
      : _points = candidates.map((item) {
          final lat = item.lat.clamp(-85.05112878, 85.05112878) * math.pi / 180;
          return (
            item: item,
            x: (item.lon + 180) / 360,
            y: (1 - math.log(math.tan(lat) + 1 / math.cos(lat)) / math.pi) / 2,
          );
        }).toList()..sort((a, b) {
          if (a.item.protected != b.item.protected) return a.item.protected ? -1 : 1;
          final priority = b.item.priority.compareTo(a.item.priority);
          return priority != 0 ? priority : a.item.id.compareTo(b.item.id);
        });

  ({Set<String> symbols, Set<String> labels}) layout(double zoom, {required bool smart}) {
    final world = 256 * math.pow(2, zoom.clamp(0, 24)).toDouble();
    final gap = zoom < 5 ? 36.0 : zoom < 7 ? 28.0 : 18.0;
    final icons = _Spacing(gap, gap);
    final text = zoom < 8 ? _Spacing(104, 40) : _Spacing(72, 26);
    final symbols = <String>{}, labels = <String>{};
    for (final p in _points) {
      final x = p.x * world, y = p.y * world;
      final keep = p.item.protected;
      if (smart && zoom < 9 && !icons.reserve(x, y, keep)) continue;
      symbols.add(p.item.id);
      if (!smart || text.reserve(x, y, keep)) labels.add(p.item.id);
    }
    return (symbols: symbols, labels: labels);
  }
}

class _Spacing {
  final double width, height;
  final _cells = <(int, int), List<(double, double)>>{};
  _Spacing(this.width, this.height);

  bool reserve(double x, double y, bool keep) {
    final gx = (x / width).floor(), gy = (y / height).floor();
    if (!keep) {
      for (var dx = -1; dx <= 1; dx++) {
        for (var dy = -1; dy <= 1; dy++) {
          final nearby = _cells[(gx + dx, gy + dy)];
          if (nearby == null) continue;
          for (final p in nearby) {
            if ((p.$1 - x).abs() < width && (p.$2 - y).abs() < height) {
              return false;
            }
          }
        }
      }
    }
    _cells.putIfAbsent((gx, gy), () => []).add((x, y));
    return true;
  }
}

Set<String> visibleLabelIds(Iterable<LabelCandidate> candidates,
    {required double zoom, required bool smart}) =>
    MarkerIndex(candidates).layout(zoom, smart: smart).labels;
