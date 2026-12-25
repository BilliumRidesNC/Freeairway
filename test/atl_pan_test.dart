import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/widgets/render_window.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('regional catalog pan around KATL retains every edge candidate', () {
    final points = <LatLng>[];
    for (final state in ['GA', 'DC', 'NC', 'SC', 'VA']) {
      final file = File('assets/data/packs/$state.json');
      final pack = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      for (final p in pack['waypoints'] as List) {
        points.add(LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()));
      }
    }
    // Conservative rectangle using equatorial degrees per pixel on both axes.
    RenderWindow? cached;
    var refreshes = 0;
    var frames = 0;
    var peak = 0;
    var retained = <LatLng>{};
    for (var zoom = 9; zoom <= 11; zoom++) {
      final scale = 360 / (256 << zoom);
      final margin = 48 * scale;
      for (var i = 0; i <= 300; i++) {
        final lon = -84.42786 + .9 * math.sin(i * .03);
        final lat = 33.6367 + .4 * math.cos(i * .04);
        final view = LatLngBounds(
          LatLng(lat - 400 * scale, lon - 200 * scale),
          LatLng(lat + 400 * scale, lon + 200 * scale),
        );
        if (cached == null || !cached.covers(view, margin: margin)) {
          cached = RenderWindow.around(view, margin: margin);
          retained = points.where(cached.contains).toSet();
          peak = math.max(peak, retained.length);
          refreshes++;
        }
        for (final point in points) {
          if ((point.latitude - lat).abs() <= 448 * scale &&
              (point.longitude - lon).abs() <= 248 * scale &&
              !retained.contains(point)) {
            fail('Lost $point at zoom $zoom on step $i');
          }
        }
        frames++;
      }
    }
    expect(peak, greaterThan(0));
    expect(peak, lessThan(points.length ~/ 2));
    expect(refreshes, lessThan(frames ~/ 2));
  });
}
