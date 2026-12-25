import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

/// Preview only. Coordinates are WGS84 GeoJSON longitude/latitude, unrounded.
class AirspacePack {
  final DateTime effective;
  final DateTime expires;
  final List<double> bounds; // west, south, east, north
  final List<AirspaceFeature> features;

  AirspacePack._(this.effective, this.expires, this.bounds, this.features);

  static Future<AirspacePack?> load() async {
    try {
      final data = await rootBundle.load('assets/data/airspace_preview.json.gz');
      return await compute(_decodeAirspacePack, data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    } catch (_) {
      return null; // Fail closed if the optional asset is absent or malformed.
    }
  }

  static AirspacePack parse(String raw) {
    final doc = jsonDecode(raw) as Map<String, dynamic>;
    if (doc['schema'] != 1 || doc['available'] != true ||
        !(doc['sourceSha256'] is String) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(doc['sourceSha256'] as String)) {
      throw const FormatException('Unavailable or invalid airspace preview');
    }
    final effective = DateTime.parse(doc['effective'] as String).toUtc();
    final expires = DateTime.parse(doc['expires'] as String).toUtc();
    if (!effective.isBefore(expires)) {
      throw const FormatException('Invalid airspace cycle');
    }
    final bounds = (doc['bounds'] as List).map((x) => (x as num).toDouble()).toList();
    if (bounds.length != 4 || bounds.any((x) => !x.isFinite) ||
        bounds[0] < -180 || bounds[2] > 180 || bounds[1] < -90 ||
        bounds[3] > 90 || bounds[0] >= bounds[2] || bounds[1] >= bounds[3]) {
      throw const FormatException('Invalid airspace coverage');
    }
    final features = (doc['features'] as List)
        .map((x) => AirspaceFeature.fromJson(x as Map<String, dynamic>)).toList();
    if (features.isEmpty || features.map((x) => x.id).toSet().length != features.length) {
      throw const FormatException('Empty or duplicate airspace records');
    }
    return AirspacePack._(effective, expires, List.unmodifiable(bounds), List.unmodifiable(features));
  }

  bool covers(LatLng p) => p.longitude >= bounds[0] && p.longitude <= bounds[2] &&
      p.latitude >= bounds[1] && p.latitude <= bounds[3];

  String notice(DateTime now) {
    final status = now.isBefore(effective)
        ? 'NOT YET EFFECTIVE'
        : !now.isBefore(expires) ? 'EXPIRED' : 'Within date window';
    return 'FAA airspace • $status\n${effective.toIso8601String().substring(0, 10)} – ${expires.toIso8601String().substring(0, 10)} (0901Z)\nRegional B/C/D preview • Ground test only';
  }

  Iterable<AirspaceFeature> at(LatLng p, Set<String> classes) =>
      covers(p) ? features.where((f) => classes.contains(f.airspaceClass) && f.contains(p)) : const [];
}

typedef RingBox = ({double south, double north, double west, double east});

class AirspaceFeature {
  final List<RingBox> boxes;
  final String id, name, airspaceClass, lower, upper, hours, remarks;
  final bool exclusion;
  final List<List<List<LatLng>>> polygons;

  AirspaceFeature._(this.id, this.name, this.airspaceClass, this.lower, this.upper,
      this.hours, this.remarks, this.exclusion, this.polygons, this.boxes);

  factory AirspaceFeature.fromJson(Map<String, dynamic> json) {
    final cls = json['class'] as String;
    if (!{'B', 'C', 'D'}.contains(cls)) {
      throw const FormatException('Unsupported preview airspace class');
    }
    final geom = json['geometry'] as Map<String, dynamic>;
    final coordinates = geom['coordinates'] as List;
    final parts = switch (geom['type']) {
      'Polygon' => [coordinates],
      'MultiPolygon' => coordinates,
      _ => throw const FormatException('Unsupported airspace geometry'),
    };
    // Computed once in the decoder isolate, in polygon/ring order.
    final boxes = <RingBox>[];
    final polygons = parts.map((part) => (part as List).map((ring) {
      double south = 90, north = -90, west = 180, east = -180;
      final points = (ring as List).map((coord) {
        final xy = coord as List;
        final lon = (xy[0] as num).toDouble();
        final lat = (xy[1] as num).toDouble();
        if (!lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180) {
          throw const FormatException('Invalid airspace coordinate');
        }
        if (lat < south) south = lat;
        if (lat > north) north = lat;
        if (lon < west) west = lon;
        if (lon > east) east = lon;
        return LatLng(lat, lon);
      }).toList();
      if (points.length < 4 || points.first.latitude != points.last.latitude || points.first.longitude != points.last.longitude) {
        throw const FormatException('Unclosed airspace ring');
      }
      boxes.add((south: south, north: north, west: west, east: east));
      return points;
    }).toList()).toList();
    if (polygons.isEmpty || polygons.any((p) => p.isEmpty)) {
      throw const FormatException('Empty airspace geometry');
    }
    return AirspaceFeature._(json['id'] as String, json['name'] as String, cls,
        json['lower'] as String, json['upper'] as String, json['hours'] as String,
        json['remarks'] as String, json['exclusion'] as bool, polygons, List.unmodifiable(boxes));
  }

  /// A boundary crossing is ambiguous in a display-only preview; no clearance
  /// or altitude decisions are inferred. Interior rings are exclusions.
  bool contains(LatLng p) => polygons.any((poly) =>
      _insideRing(p, poly.first) && !poly.skip(1).any((hole) => _insideRing(p, hole)));

  static bool _insideRing(LatLng p, List<LatLng> ring) {
    var inside = false;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final a = ring[i], b = ring[j];
      if ((a.latitude > p.latitude) != (b.latitude > p.latitude) &&
          p.longitude < (b.longitude - a.longitude) * (p.latitude - a.latitude) /
              (b.latitude - a.latitude) + a.longitude) {
        inside = !inside;
      }
    }
    return inside;
  }
}

AirspacePack _decodeAirspacePack(Uint8List compressed) =>
    AirspacePack.parse(utf8.decode(gzip.decode(compressed)));
