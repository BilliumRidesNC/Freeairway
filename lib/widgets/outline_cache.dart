import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/airspace_pack.dart';

import 'render_window.dart';

Color airspaceColor(String cls) => switch (cls) {
      'A' => const Color(0xFF80E7FF),
      'E' => const Color(0xFFEB98FF),
      'AWY' => const Color(0xFF9DE3D5),
      'MOA' => const Color(0xFFFFAA58),
      'P' => const Color(0xFFFF5757),
      'R' => const Color(0xFFFF7E93),
      'W' => const Color(0xFFFFDD60),
      'ALERT' => const Color(0xFFFFD298),
      'NSA' => const Color(0xFFC0B8FF),
      'B' => const Color(0xFF4D9BFF),
      'C' => const Color(0xFFCF62B4),
      _ => const Color(0xFF4D9BFF),
    };

/// Display only. The pack and the route/point inspection geometry are untouched.
class OutlineCache {
  RenderWindow? _window;
  Set<String>? _classes;
  final AirspacePack pack;
  final _lines = <AirspaceFeature, List<Polyline>>{};
  bool _overview = false;
  final Polyline frame;
  List<Polyline> _last = const [];
  Widget? _layer;

  OutlineCache(this.pack)
      : frame = Polyline(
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
        );

  List<Polyline> _build(AirspaceFeature feature) {
    final rings = _overview && feature.overview != null
        ? feature.overview!
        : feature.polygons.expand((p) => p);
    return [
      for (final ring in rings)
        Polyline(
          points: ring,
          color: feature.exclusion
              ? Colors.amber
              : airspaceColor(feature.airspaceClass),
          strokeWidth:
              const {'E', 'AWY'}.contains(feature.airspaceClass) ? 1.5 : 2.5,
          borderStrokeWidth: 0.6,
          borderColor: Colors.black54,
          pattern: feature.exclusion
              ? const StrokePattern.dotted()
              : const {'D', 'E', 'MOA', 'AWY'}.contains(feature.airspaceClass)
                  ? StrokePattern.dashed(segments: const [8, 5])
                  : const StrokePattern.solid(),
        )
    ];
  }

  List<Polyline> select(LatLngBounds view, Set<String> classes,
      {bool overview = false}) {
    if (_overview != overview) {
      _overview = overview;
      _window = null;
      _lines.clear();
    }
    if (_window?.covers(view) == true && setEquals(_classes, classes))
      return _last;
    final window = RenderWindow.around(view);
    _window = window;
    _classes = Set.of(classes);
    final next = <Polyline>[if (!pack.national) frame];
    for (final feature in pack.candidates(
        window.west, window.south, window.east, window.north)) {
      // Reference lookups carry no independently verified map boundary.
      if (feature.airspaceClass == 'RULE' ||
          !classes.contains(feature.airspaceClass)) continue;
      final lines = _lines.putIfAbsent(feature, () => _build(feature));
      for (var i = 0; i < lines.length; i++) {
        final b = feature.boxes[i];
        if (b.north < window.south ||
            b.south > window.north ||
            b.east < window.west ||
            b.west > window.east) continue;
        next.add(lines[i]);
      }
    }
    if (_last.length == next.length) {
      var same = true;
      for (var i = 0; i < next.length; i++) {
        if (!identical(next[i], _last[i])) {
          same = false;
          break;
        }
      }
      if (same) return _last;
    }
    _layer = null;
    return _last = List<Polyline>.unmodifiable(next);
  }

  Widget layer(BuildContext context, Set<String> classes) {
    final camera = MapCamera.of(context);
    final lines =
        select(camera.visibleBounds, classes, overview: camera.zoom < 12);
    return _layer ??=
        PolylineLayer(simplificationTolerance: 0.3, polylines: lines);
  }
}
