import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

/// A single buffered rectangle. Refresh before the visible area reaches an
/// edge, or after zooming in enough to retain a much larger area than needed.
class RenderWindow {
  final double west, south, east, north;

  const RenderWindow._(this.west, this.south, this.east, this.north);

  factory RenderWindow.around(LatLngBounds view, {double margin = 0}) {
    final sw = view.southWest, ne = view.northEast;
    final dx = (ne.longitude - sw.longitude) * .2 + margin;
    final dy = (ne.latitude - sw.latitude) * .2 + margin;
    return RenderWindow._(sw.longitude - dx, sw.latitude - dy,
        ne.longitude + dx, ne.latitude + dy);
  }

  bool covers(LatLngBounds view, {double margin = 0}) {
    final sw = view.southWest, ne = view.northEast;
    final width = ne.longitude - sw.longitude;
    final height = ne.latitude - sw.latitude;
    return width > 0 && height > 0 &&
        east - west <= 2 * (width + margin) &&
        north - south <= 2 * (height + margin) &&
        west <= sw.longitude - margin - width * .05 &&
        east >= ne.longitude + margin + width * .05 &&
        south <= sw.latitude - margin - height * .05 &&
        north >= ne.latitude + margin + height * .05;
  }

  bool contains(LatLng point) =>
      point.latitude >= south && point.latitude <= north &&
      point.longitude >= west && point.longitude <= east;
}

/// Scoped to one parent build so weather, label and selection changes always
/// replace the marker snapshot. MapCamera changes alone reuse the current layer.
Widget bufferedMarkers<T>(List<T> items, LatLng Function(T) position,
    Marker Function(T) buildMarker) {
  RenderWindow? previous;
  MarkerLayer? layer;
  return Builder(builder: (context) {
    final camera = MapCamera.of(context);
    final view = camera.visibleBounds;
    // Web Mercator longitude degrees/pixel also upper-bound latitude
    // degrees/pixel. 48 px exceeds half the diagonal of a rotated 68x52 label.
    final margin = 48 * 360 / (256 * math.pow(2, camera.zoom));
    if (previous?.covers(view, margin: margin) == true) return layer!;
    final window = RenderWindow.around(view, margin: margin);
    previous = window;
    layer = MarkerLayer(markers: [
      for (final item in items)
        if (window.contains(position(item))) buildMarker(item),
    ]);
    return layer!;
  });
}
