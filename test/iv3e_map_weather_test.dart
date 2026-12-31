import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/main.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/models/station_weather.dart';
import 'package:freeairway/services/station_store.dart';
import 'package:freeairway/services/weather_corridor.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'support/metar_fixture.dart';

final _now = DateTime.utc(2026, 12, 31, 16);
List<String> _ids(Uri uri) => uri.queryParameters['ids']!.split(',');
String _id(int i) => 'Q' + String.fromCharCodes([65 + i ~/ 676,
    65 + i ~/ 26 % 26, 65 + i % 26]);

void main() {
  test('a dense pan reprioritizes retained unsent stations before the next batch', () async {
    final sent = <List<String>>[];
    final gate = Completer<http.Response>();
    final store = StationStore((uri) async {
      sent.add(_ids(uri));
      if (sent.length == 1) return gate.future;
      return http.Response('', 204);
    }, wait: (_) async {});
    addTearDown(store.dispose);
    final ids = List.generate(300, _id);
    final first = store.refresh(ids, viewport: true);
    final second = store.refresh(ids.reversed, viewport: true);
    gate.complete(http.Response('', 204));
    await Future.wait([first, second]);
    expect(sent.length, 6);
    expect(sent.expand((s) => s).toSet().length, 300);
    expect(sent[1], ids.reversed.take(50));
  });

  test('a former route point retained only as local loses priority on edit', () async {
    final sent = <List<String>>[];
    final gate = Completer<http.Response>();
    final store = StationStore((uri) async {
      sent.add(_ids(uri));
      if (sent.length == 1) return gate.future;
      return http.Response('', 204);
    }, wait: (_) async {});
    addTearDown(store.dispose);
    final busy = store.refresh(['KATL'], viewport: true);
    final old = store.refresh(['KPDK','KFTY','KRYY'], viewport: true, priority: ['KPDK']);
    final edit = store.refresh(['KRYY','KFTY','KPDK'], viewport: true, priority: ['KRYY']);
    gate.complete(http.Response('', 204));
    await Future.wait([busy, old, edit]);
    expect(sent.last, ['KRYY','KFTY','KPDK']);
  });

  test('25 NM edge follows the mapped parallel, not the great-circle bow', () {
    final edge = 25 / earthRadiusNm * 180 / math.pi;
    const route = [LatLng(44,-124), LatLng(44,-100)];
    final points = [
      (id:'KAAA',pos:LatLng(44+edge,-112)),
      (id:'KBBB',pos:LatLng(44-edge,-112)),
      (id:'KCCC',pos:LatLng(44+edge+.00001,-112)),
      (id:'KDDD',pos:LatLng(44-edge-.00001,-112)),
      (id:'KEEE',pos:const LatLng(44.63,-112)),
    ];
    for (final path in [route,route.reversed.toList()]) {
      expect(corridorStations(path,points), ['KAAA','KBBB']);
    }
  });

  test('hidden Oregon route restores against national catalog and refreshes from scratch', () async {
    final manifest = jsonDecode(File('assets/data/manifest.json').readAsStringSync());
    final index = Map<String,String>.from(manifest['stateById']);
    final packs = [for (final p in manifest['packs']) RegionPack.fromJson(p)];
    final stations = <StationPoint>[
      for (final e in (manifest['weatherStations'] as Map).entries)
        (id:e.key as String, pos:parseWaypointPosition(e.value[0],e.value[1]))
    ];
    final local = stations.where((e) => index[e.id] == 'GA').toList();
    expect(local.any((s) => s.id == 'KBDN' || s.id == 'KRDM'), isFalse);
    Future<List<Waypoint>> resolve(List<String> ids) => loadRoutePoints(ids,packs,index,(p) async {
      final pack = jsonDecode(File('assets/data/${p.file}').readAsStringSync());
      return [for (final w in pack['waypoints']) Waypoint.fromJson(w)];
    });
    final disk = <String,String>{};
    SavedRouteStore open() => SavedRouteStore((k) async => disk[k],
        (k) async => null, (k,v) async { disk[k] = v; });
    final original = open();
    await original.load(resolve);
    final points = await resolve(['KDLS','KLMT']);
    await original.save(points, null);
    final restored = await open().load(resolve);
    final path = restored.points.map((w) => w.pos).toList();
    final corridor = corridorStations(path, stations);
    expect(corridor, containsAll(['KBDN','KRDM']));
    expect(corridor, isNot(contains('KEUG')));
    expect(corridorStations(path.reversed.toList(),stations), corridor);
    final targets = weatherTargets(route: restored.points.map((w) => w.weatherId),
        selected:'KATL', corridor:corridor, local:local,
        center:const LatLng(33.64,-84.43), visible:(_) => true, limit:0);
    expect(targets.take(3), ['KDLS','KLMT','KATL']);
    expect(targets, containsAll(['KBDN','KRDM']));
    final packsSent = <List<String>>[];
    StationStore session() {
      final store = StationStore((uri) async {
        final ids = _ids(uri);
        packsSent.add(ids);
        return http.Response(jsonEncode([for (final id in ids) fixtureMetar(id,_now)]),200);
      }, wait: (_) async {}, clock: () => _now);
      addTearDown(store.dispose);
      return store;
    }
    for (final store in [session(),session()]) {
      expect(store['KBDN'],isNull);
      expect(store.attempted('KRDM'),isFalse);
      expect(await store.refresh(targets,viewport:true),0);
      for (final id in ['KBDN','KRDM']) {
        expect(store[id]!.freshnessAt(_now),WxFreshness.current);
        expect(store[id]!.stationId,id);
      }
    }
    expect(packsSent.expand((s) => s).where((s) => s == 'KBDN').length,2);
    print('IV3E hidden OR: ${corridor.length} stations, two fresh sessions');
  });
}
