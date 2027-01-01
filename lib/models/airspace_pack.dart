import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

const inventory = {
  'B': 369,
  'C': 340,
  'D': 578,
  'E': 4340,
  'A': 24,
  'MOA': 702,
  'R': 531,
  'W': 211,
  'P': 13,
  'ALERT': 62,
  'NSA': 16,
  'AWY': 824,
  'RULE': 10
};
const specialUse = {'MOA', 'P', 'R', 'W', 'ALERT', 'NSA'};
const referenceLayers = {'RULE', 'AWY'};
String airspaceLabel(String cls) => switch (cls) {
      'P' => 'Prohibited',
      'R' => 'Restricted',
      'W' => 'Warning area',
      'ALERT' => 'Alert area',
      'NSA' => 'National security area',
      'MOA' => 'Military operations area',
      'AWY' => 'Class E airway reference',
      'RULE' => 'Review required',
      _ => 'Class $cls',
    };

/// Static US ground-test catalog. Jurisdiction and activity are not inferred.
class AirspacePack {
  final DateTime effective;
  final DateTime expires;
  final List<double> bounds; // west, south, east, north
  final List<AirspaceFeature> features;

  final bool national;
  final _cells = <int, List<int>>{};

  AirspacePack._(this.effective, this.expires, this.bounds, this.features,
      {this.national = false}) {
    for (var i = 0; i < features.length; i++) {
      for (final box in features[i].boxes) {
        for (final cell in _keys(box.west, box.south, box.east, box.north)) {
          (_cells[cell] ??= []).add(i);
        }
      }
    }
  }

  // Search windows only, never national borders or claims of jurisdiction.
  // Keep Alaska split at the antimeridian and the island groups separate.
  static const windows = [
    [-131.0, 23.0, -65.0, 50.0],
    [-180.0, 48.0, -126.0, 83.0],
    [160.0, 48.0, 180.0, 76.0],
    [-180.0, 16.0, -150.0, 31.0],
    [-100.0, 15.0, -61.0, 46.0],
    [141.0, 9.0, 150.0, 22.0],
    [-172.0, -16.0, -168.0, -12.0],
  ];
  Iterable<List<double>> get searchWindows => national ? windows : [bounds];

  bool coversBox(double west, double south, double east, double north) =>
      searchWindows.any((b) =>
          west >= b[0] && south >= b[1] && east <= b[2] && north <= b[3]);

  static Iterable<int> _keys(
      double west, double south, double east, double north) sync* {
    for (int x = west.floor(); x <= east.floor(); x++) {
      for (int y = south.floor(); y <= north.floor(); y++) {
        yield x * 256 + y;
      }
    }
  }

  List<AirspaceFeature> candidates(
      double west, double south, double east, double north) {
    final ids = <int>{};
    for (final cell in _keys(west, south, east, north)) {
      final hits = _cells[cell];
      if (hits != null) ids.addAll(hits);
    }
    return [
      for (final i in ids.toList()..sort())
        if (features[i].boxes.any((b) =>
            b.east >= west &&
            b.west <= east &&
            b.north >= south &&
            b.south <= north))
          features[i]
    ];
  }

  AirspacePack subset(List<AirspaceFeature> selected) =>
      AirspacePack._(effective, expires, bounds, selected, national: national);

  // The records are framed one per line within a valid JSON document.
  // Stream them into packed double arrays without a national JSON object tree.
  static Future<AirspacePack> decodeNational(Uint8List compressed) async {
    if (compressed.length > 144 * 1024 * 1024)
      throw const FormatException('Oversize pack');
    Iterable<List<int>> blocks() sync* {
      const step = 65536;
      for (int i = 0; i < compressed.length; i += step) {
        yield Uint8List.sublistView(compressed, i,
            i + step > compressed.length ? compressed.length : i + step);
      }
    }

    final lines = Stream<List<int>>.fromIterable(blocks())
        .transform(gzip.decoder)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    final features = <AirspaceFeature>[];
    final ids = <String>{};
    final total = inventory.values.reduce((a, b) => a + b);
    const sources = {
      'air': 'f1853fe928bb25df346d170d2fdcc1422aaacc58ba9e741e25285e12f349e61c',
      'NAV': '5497c81875e341db10b7eb611ecfe0398f299393917f2b9afb326e90ac92c842',
      'FIX': '86337e2eae6603cd94dad9c1e5afdabda49980a1fb124f7762ee5c344c6c967e',
      'AWY': 'acd3167dd18b9cfe045fc61f19f83c787d2404f5af4379fefdec29a2654171e8',
      'saa': '14c2ce2c8fd1e08450e5e8dfb4cd7f0cc3b4702b1c11898ee72d7fbf17e821d9',
      'states':
          '9cbfe171dad1555e11770c981d8f4db9e687a65c86f5bdae684eeb487e2e9b80',
      'Boundary_Airspace':
          '2711425d55f551d1441a441ec14c547b72556ec22ae55db0a34f5a53f1916ff5',
      'Special_Use_Airspace':
          'a159ce136b003ed5a0f015f675a65f4e04a7f261cd2412346f3fdf2c05579cef',
      'ATS_Route':
          'd952abe45effb408bb0f54569b5863d791ca9b2dd277a3a6935942816ea99a8e',
      'Route_Airspace':
          '870bdd585b0f1ea037c6509774de27e48007f99ef7411d919b98ccb0753cf5bf',
      'sea': '48965b82bef1bc7611d94c2d52d4cd45ef5fd9e63897c650b00d9f739e9e11b6'
    };
    final counts = <String, int>{};
    var vertices = 0, exclusions = 0;
    var header = false, done = false;
    final start = DateTime.utc(2026, 12, 24, 9, 1);
    final end = DateTime.utc(2027, 1, 21, 9, 1);
    await for (final line in lines) {
      if (!header) {
        final meta = jsonDecode('${line}]}') as Map;
        if (meta['schema'] != 3 ||
            !mapEquals(Map<String, String>.from(meta['sources']), sources) ||
            meta['available'] != true ||
            meta['sourceSha256'] !=
                'f1853fe928bb25df346d170d2fdcc1422aaacc58ba9e741e25285e12f349e61c' ||
            DateTime.parse(meta['effective']) != start ||
            DateTime.parse(meta['expires']) != end ||
            meta['bcdVertices'] != 4151323 ||
            meta['exclusions'] != 239 ||
            !mapEquals(Map<String, int>.from(meta['classCounts']), inventory) ||
            meta['features'] is! List ||
            (meta['features'] as List).isNotEmpty ||
            !listEquals(List<num>.from(meta['bounds']), [-180, -85, 180, 85])) {
          throw const FormatException('Wrong national airspace edition');
        }
        header = true;
        continue;
      }
      if (done) throw const FormatException('Extra airspace content');
      if (line == ']}') {
        done = true;
        continue;
      }
      if (line.endsWith(',') != (features.length < total - 1)) {
        throw const FormatException('Invalid airspace frame');
      }
      final row = jsonDecode(
          line.endsWith(',') ? line.substring(0, line.length - 1) : line);
      final f = AirspaceFeature.fromJson(row, packed: true);
      if (f.name.trim().isEmpty || f.id.isEmpty || !ids.add(f.id)) {
        throw const FormatException('Missing or duplicate feature identity');
      }
      for (final b in f.boxes) {
        if (!windows.any((w) =>
            w[0] <= b.west &&
            w[1] <= b.south &&
            w[2] >= b.east &&
            w[3] >= b.north)) {
          throw FormatException('Outside indexed US regions ${f.id} $b');
        }
      }
      features.add(f);
      if (const {'B', 'C', 'D'}.contains(f.airspaceClass)) {
        for (final ring in f.polygons.single) {
          vertices += ring.length;
        }
      }
      if (f.exclusion) exclusions++;
      counts.update(f.airspaceClass, (n) => n + 1, ifAbsent: () => 1);
    }
    if (!done ||
        !mapEquals(counts, inventory) ||
        vertices != 4151323 ||
        exclusions != 239) {
      throw const FormatException('Incomplete national airspace');
    }
    return AirspacePack._(
        start, end, const [-180, -85, 180, 85], List.unmodifiable(features),
        national: true);
  }

  static Future<AirspacePack?> load() async {
    try {
      final data =
          await rootBundle.load('assets/data/airspace_preview.json.gz');
      return await compute(decodeNational,
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    } catch (_) {
      return null; // Fail closed if the optional asset is absent or malformed.
    }
  }

  static AirspacePack parse(String raw) {
    final doc = jsonDecode(raw) as Map<String, dynamic>;
    if (doc['schema'] != 1 ||
        doc['available'] != true ||
        !(doc['sourceSha256'] is String) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(doc['sourceSha256'] as String)) {
      throw const FormatException('Unavailable or invalid airspace preview');
    }
    final effective = DateTime.parse(doc['effective'] as String).toUtc();
    final expires = DateTime.parse(doc['expires'] as String).toUtc();
    if (!effective.isBefore(expires)) {
      throw const FormatException('Invalid airspace cycle');
    }
    final bounds =
        (doc['bounds'] as List).map((x) => (x as num).toDouble()).toList();
    if (bounds.length != 4 ||
        bounds.any((x) => !x.isFinite) ||
        bounds[0] < -180 ||
        bounds[2] > 180 ||
        bounds[1] < -90 ||
        bounds[3] > 90 ||
        bounds[0] >= bounds[2] ||
        bounds[1] >= bounds[3]) {
      throw const FormatException('Invalid airspace coverage');
    }
    final features = (doc['features'] as List)
        .map((x) => AirspaceFeature.fromJson(x as Map<String, dynamic>))
        .toList();
    if (features.isEmpty ||
        features.map((x) => x.id).toSet().length != features.length) {
      throw const FormatException('Empty or duplicate airspace records');
    }
    return AirspacePack._(effective, expires, List.unmodifiable(bounds),
        List.unmodifiable(features));
  }

  bool covers(LatLng p) =>
      coversBox(p.longitude, p.latitude, p.longitude, p.latitude);

  String notice(DateTime now) {
    final status = now.isBefore(effective)
        ? 'NOT YET EFFECTIVE'
        : !now.isBefore(expires)
            ? 'EXPIRED'
            : 'Within date window';
    return 'FAA airspace • $status\n${effective.toIso8601String().substring(0, 10)} – ${expires.toIso8601String().substring(0, 10)} (0901Z)\nStatic US preview • Activity unverified • Ground test';
  }

  Iterable<AirspaceFeature> at(LatLng p, Set<String> classes) => covers(p)
      ? candidates(p.longitude, p.latitude, p.longitude, p.latitude)
          .where((f) => classes.contains(f.airspaceClass) && f.contains(p))
      : const [];
}

typedef RingBox = ({double south, double north, double west, double east});

class AirspaceFeature {
  final List<RingBox> boxes;
  final String id,
      name,
      airspaceClass,
      lower,
      upper,
      hours,
      remarks,
      definition;
  final bool exclusion;
  final List<List<List<LatLng>>> polygons;
  final List<List<LatLng>>? overview;

  AirspaceFeature._(
      this.id,
      this.name,
      this.airspaceClass,
      this.lower,
      this.upper,
      this.hours,
      this.remarks,
      this.exclusion,
      this.polygons,
      this.boxes,
      [this.overview,
      this.definition = '']);

  factory AirspaceFeature.fromJson(Map<String, dynamic> json,
      {bool packed = false}) {
    final cls = json['class'] as String;
    if (!inventory.containsKey(cls)) {
      throw const FormatException('Unsupported preview airspace class');
    }
    final geom = json['geometry'] as Map<String, dynamic>;
    if (packed) {
      if (geom['type'] != 'Polygon64')
        throw const FormatException('Wrong geometry');
      final rings = (geom['rings'] as List).map((r) => _PackedRing(r)).toList();
      final low =
          (geom['overview'] as List).map((r) => _PackedRing(r)).toList();
      if (rings.isEmpty || (low.isNotEmpty && low.length != rings.length))
        throw const FormatException('Missing rings');
      final parts = List<int>.from(geom['parts'] ?? [rings.length]);
      if (parts.any((n) => n < 1) ||
          parts.fold<int>(0, (n, b) => n + b) != rings.length) {
        throw const FormatException('Invalid polygon parts');
      }
      final polygons = <List<List<LatLng>>>[];
      var i = 0;
      for (final count in parts) {
        polygons.add(rings.sublist(i, i + count));
        i += count;
      }
      if (specialUse.contains(cls) &&
          (json['definition'] as String).trim().isEmpty) {
        throw const FormatException('Missing published SUA description');
      }
      return AirspaceFeature._(
          json['id'],
          json['name'],
          cls,
          json['lower'],
          json['upper'],
          json['hours'],
          json['remarks'],
          json['exclusion'],
          polygons,
          [for (final r in rings) r.box],
          low.isEmpty ? null : low,
          json['definition'] ?? '');
    }
    final coordinates = geom['coordinates'] as List;
    final parts = switch (geom['type']) {
      'Polygon' => [coordinates],
      'MultiPolygon' => coordinates,
      _ => throw const FormatException('Unsupported airspace geometry'),
    };
    // Computed once in the decoder isolate, in polygon/ring order.
    final boxes = <RingBox>[];
    final polygons = parts
        .map((part) => (part as List).map((ring) {
              double south = 90, north = -90, west = 180, east = -180;
              final points = (ring as List).map((coord) {
                final xy = coord as List;
                final lon = (xy[0] as num).toDouble();
                final lat = (xy[1] as num).toDouble();
                if (!lat.isFinite ||
                    !lon.isFinite ||
                    lat.abs() > 90 ||
                    lon.abs() > 180) {
                  throw const FormatException('Invalid airspace coordinate');
                }
                if (lat < south) south = lat;
                if (lat > north) north = lat;
                if (lon < west) west = lon;
                if (lon > east) east = lon;
                return LatLng(lat, lon);
              }).toList();
              if (points.length < 4 ||
                  points.first.latitude != points.last.latitude ||
                  points.first.longitude != points.last.longitude) {
                throw const FormatException('Unclosed airspace ring');
              }
              boxes.add((south: south, north: north, west: west, east: east));
              return points;
            }).toList())
        .toList();
    if (polygons.isEmpty || polygons.any((p) => p.isEmpty)) {
      throw const FormatException('Empty airspace geometry');
    }
    return AirspaceFeature._(
        json['id'] as String,
        json['name'] as String,
        cls,
        json['lower'] as String,
        json['upper'] as String,
        json['hours'] as String,
        json['remarks'] as String,
        json['exclusion'] as bool,
        polygons,
        List.unmodifiable(boxes));
  }

  /// Report boundary contacts on shells and holes conservatively. No clearance
  /// or altitude decisions are inferred. Interior rings are exclusions.
  bool contains(LatLng p) => polygons.any((poly) =>
      _insideRing(p, poly.first) != false &&
      !poly.skip(1).any((hole) => _insideRing(p, hole) == true));

  // null denotes a boundary contact.
  static bool? _insideRing(LatLng p, List<LatLng> ring) {
    var inside = false;
    var b = ring.first;
    for (var i = 1; i < ring.length; i++) {
      final a = b;
      b = ring[i];
      if ((p.longitude - a.longitude) * (p.longitude - b.longitude) <= 0 &&
          (p.latitude - a.latitude) * (p.latitude - b.latitude) <= 0 &&
          ((b.longitude - a.longitude) * (p.latitude - a.latitude) -
                      (b.latitude - a.latitude) * (p.longitude - a.longitude))
                  .abs() <=
              1e-14) {
        return null;
      }
      if ((a.latitude > p.latitude) != (b.latitude > p.latitude) &&
          p.longitude <
              (b.longitude - a.longitude) *
                      (p.latitude - a.latitude) /
                      (b.latitude - a.latitude) +
                  a.longitude) {
        inside = !inside;
      }
    }
    return inside;
  }
}

// A view with two IEEE-754 doubles per vertex, rather than millions of objects.
class _PackedRing extends ListBase<LatLng> {
  final ByteData data;
  late final RingBox box;
  _PackedRing(String encoded)
      : data = ByteData.sublistView(base64Decode(encoded)) {
    if (length < 4 || data.lengthInBytes % 16 != 0 || first != last) {
      throw const FormatException('Unclosed or truncated boundary');
    }
    double south = 90, north = -90, west = 180, east = -180;
    var previous = first.longitude;
    for (var i = 0; i < length; i++) {
      final x = data.getFloat64(16 * i, Endian.little);
      final y = data.getFloat64(16 * i + 8, Endian.little);
      if (!x.isFinite ||
          !y.isFinite ||
          x.abs() > 180 ||
          y.abs() > 85 ||
          (x - previous).abs() > 180) {
        throw const FormatException('Invalid boundary coordinate');
      }
      previous = x;
      if (x < west) west = x;
      if (x > east) east = x;
      if (y < south) south = y;
      if (y > north) north = y;
    }
    box = (south: south, north: north, west: west, east: east);
  }
  @override
  int get length => data.lengthInBytes ~/ 16;
  @override
  LatLng operator [](int i) => LatLng(
      data.getFloat64(i * 16 + 8, Endian.little),
      data.getFloat64(i * 16, Endian.little));
  @override
  void operator []=(int i, LatLng value) =>
      throw UnsupportedError('Immutable ring');
  @override
  set length(int value) => throw UnsupportedError('Immutable ring');
}
