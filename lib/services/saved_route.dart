part of '../main.dart';

/// Saved coordinates are comparison data only. All planning points must come
/// from the installed catalog, even for states disabled in map discovery.
Future<List<Waypoint>> loadRoutePoints(
  List<String> ids,
  List<RegionPack> packs,
  Map<String, String> index,
  Future<List<Waypoint>> Function(RegionPack) read,
) async {
  if (ids.isEmpty) return [];
  if (packs.isEmpty || index.isEmpty) {
    throw const FormatException('Waypoint catalog unavailable. Restart with a valid database.');
  }
  final wanted = ids.toSet();
  final missing = wanted.where((id) => !index.containsKey(id)).toList();
  if (missing.isNotEmpty) throw FormatException('Missing: ${missing.join(", ")}');
  final states = wanted.map((id) => index[id]!).toSet();
  final points = <Waypoint>[];
  for (final pack in packs.where((p) => states.contains(p.state))) {
    final rows = await read(pack);
    for (final w in rows.where((w) => wanted.contains(w.id))) {
      if (index[w.id] != pack.state) throw FormatException('Wrong region for ${w.id}');
      points.add(w);
    }
  }
  return restoreRoute(ids, points);
}

class SavedRouteStore {
  static const key = 'freeairway_route_bundle_v2';
  static const legacyRoute = 'freeairway_route_v1';
  static const legacySnapshot = 'freeairway_snapshot_v1';
  final Future<String?> Function(String) read;
  final Future<List<String>?> Function(String) readList;
  final Future<void> Function(String, String) write;
  bool _unlocked = false;
  bool get unlocked => _unlocked;
  SavedRouteStore(this.read, this.readList, this.write);

  Future<({List<Waypoint> points, RouteSnapshot? snapshot, bool migrate})> load(
    Future<List<Waypoint>> Function(List<String>) resolve,
  ) async {
    _unlocked = false;
    final raw = await read(key);
    final List<String> ids;
    List<dynamic>? references;
    Object? snapshot;
    if (raw == null) {
      ids = await readList(legacyRoute) ?? [];
      final old = await read(legacySnapshot);
      if (old != null) snapshot = jsonDecode(old);
    } else {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['version'] != 2 || !data.containsKey('snapshot')) {
        throw const FormatException('Unrecognized route data.');
      }
      references = data['points'] as List;
      ids = references.map((p) => p['id'] as String).toList();
      snapshot = data['snapshot'];
    }
    final points = await resolve(ids);
    if (!listEquals(ids, points.map((w) => w.id).toList())) {
      throw const FormatException('Incomplete route.');
    }
    if (references != null) {
      for (var i = 0; i < points.length; i++) {
        final w = points[i];
        final saved = references[i];
        if (saved['lat'] != w.pos.latitude || saved['lon'] != w.pos.longitude ||
            saved['vor'] != w.isVor) {
          throw FormatException('${w.id} changed position or type. Review the database before replanning.');
        }
      }
    }
    final baseline = snapshot == null ? null :
        RouteSnapshot.fromJson(snapshot as Map<String, dynamic>);
    _unlocked = true;
    return (points: points, snapshot: baseline,
        migrate: raw == null && (ids.isNotEmpty || baseline != null));
  }

  Future<void> save(List<Waypoint> points, RouteSnapshot? snapshot) async {
    if (!_unlocked) throw StateError('Saved route is protected');
    await write(key, _encode(points, snapshot));
  }

  /// Only the explicit discard action may replace an unreadable record.
  Future<void> discard() async {
    await write(key, _encode([], null));
    _unlocked = true;
  }

  String _encode(List<Waypoint> points, RouteSnapshot? snapshot) => jsonEncode({
    'version': 2,
    'points': [
      for (final w in points)
        {'id': w.id, 'lat': w.pos.latitude, 'lon': w.pos.longitude, 'vor': w.isVor},
    ],
    'snapshot': snapshot?.toJson(),
  });
}
