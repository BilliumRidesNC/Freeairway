import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/airspace_pack.dart';

import 'render_window.dart';

Color airspaceColor(String cls) => switch (cls) {
    'B' => const Color(0xFF4D9BFF),
    'C' => const Color(0xFFCF62B4),
    _ => const Color(0xFF4D9BFF),
  };

/// Display only. The pack and the route/point inspection geometry are untouched.
class OutlineCache {
  RenderWindow? _window;
  Set<String>? _classes;
  final _lines = <({String cls, RingBox box, Polyline line})>[];
  final Polyline frame;
  List<Polyline> _last = const [];
  Widget? _layer;

  OutlineCache(AirspacePack pack) : frame = Polyline(
        points: [
          LatLng(pack.bounds[1], pack.bounds[0]),
          LatLng(pack.bounds[1], pack.bounds[2]),
          LatLng(pack.bounds[3], pack.bounds[2]),
          LatLng(pack.bounds[3], pack.bounds[0]),
          LatLng(pack.bounds[1], pack.bounds[0]),
        ],
        color: Colors.grey,
        strokeWidth: 1.5,
        pattern: const StrokePattern.dotted(),
      ) {
    for (final feature in pack.features) {
      var i = 0;
      for (final polygon in feature.polygons) {
        for (final ring in polygon) {
          _lines.add((cls: feature.airspaceClass, box: feature.boxes[i++], line: Polyline(
                points: ring,
                color: feature.exclusion ? Colors.amber : airspaceColor(feature.airspaceClass),
                strokeWidth: 2.5,
                borderStrokeWidth: 0.6,
                borderColor: Colors.black54,
                pattern: feature.exclusion ? const StrokePattern.dotted()
                    : feature.airspaceClass == 'D' ? StrokePattern.dashed(segments: const [8, 5])
                    : const StrokePattern.solid(),
              )));
        }
      }
    }
  }

  List<Polyline> select(LatLngBounds view, Set<String> classes) {
    if (_window?.covers(view) == true && setEquals(_classes, classes)) {
      return _last;
    }
    final window = RenderWindow.around(view);
    _window = window;
    _classes = Set.of(classes);
    final next = <Polyline>[frame];
    for (final item in _lines) {
      if (!classes.contains(item.cls)) continue;
      final b = item.box;
      if (b.north < window.south || b.south > window.north ||
          b.east < window.west || b.west > window.east) continue;
      next.add(item.line);
    }
    if (_last.length == next.length) {
      var same = true;
      for (var i = 0; i < next.length; i++) {
        if (!identical(next[i], _last[i])) { same = false; break; }
      }
      if (same) return _last;
    }
    _layer = null;
    return _last = List<Polyline>.unmodifiable(next);
  }

  Widget layer(BuildContext context, Set<String> classes) {
    final lines = select(MapCamera.of(context).visibleBounds, classes);
    return _layer ??= PolylineLayer(simplificationTolerance: 0.3, polylines: lines);
  }
}
