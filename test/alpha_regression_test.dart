import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/main.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/services/weather_corridor.dart';
import 'package:latlong2/latlong.dart';

void main() {
  final manifest = File('assets/data/manifest.json');
  test('generated packs preserve route identity and Oregon corridor coverage', () async {
    final data = jsonDecode(manifest.readAsStringSync()) as Map<String, dynamic>;
    final index = Map<String, String>.from(data['stateById'] as Map);
    final packs = (data['packs'] as List).cast<Map<String, dynamic>>()
        .map(RegionPack.fromJson).toList();
    Future<List<Waypoint>> restore(List<String> ids) =>
        loadRoutePoints(ids, packs, index, (pack) async {
          final file = File('assets/data/${pack.file}');
          final rows = jsonDecode(file.readAsStringSync())['waypoints'] as List;
          return rows.cast<Map<String, dynamic>>().map(Waypoint.fromJson).toList();
        });

    final pair = await restore(['KISO', 'ISO']);
    expect(pair.map((p) => p.isVor), [false, true]);
    expect(distNm(pair.first.pos, pair.last.pos), closeTo(3.43, .01));
    const trip = ['KHBI', 'KCLT', 'KATL', 'KHBI'];
    expect((await restore(trip)).map((p) => p.id), trip);

    final route = await restore(['KDLS', 'KLMT']);
    final stations = data['weatherStations'] as Map<String, dynamic>;
    final targets = corridorStations(route.map((p) => p.pos).toList(),
        stations.entries.map((entry) {
      final xy = (entry.value as List).cast<num>();
      return (id: entry.key, pos: LatLng(xy.first.toDouble(), xy.last.toDouble()));
    }));
    expect(targets, containsAll(['KBDN', 'KRDM']));
    expect(targets, isNot(contains('KEUG')));
  }, skip: !File('assets/data/packs/OR.json').existsSync());
}
