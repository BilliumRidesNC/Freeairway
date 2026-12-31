import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/main.dart';
import 'package:freeairway/models/airport_visibility.dart';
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

  test('Atlanta pan keeps route, selection and hidden corridor outside the 300 slots', () async {
    final manifest = jsonDecode(File('assets/data/manifest.json').readAsStringSync());
    final stations = weatherStationIndex(manifest['weatherStations']);
    final atl = stations.singleWhere((s) => s.id == 'KATL').pos;
    final pdk = stations.singleWhere((s) => s.id == 'KPDK').pos;
    List<String> targets(LatLng center) => weatherTargets(
      route:['KDLS','KLMT'],selected:'KFTY',corridor:['KRDM','KBDN','KLMT'],
      local:stations,center:center,visible:(p) => distNm(center,p) <= 15,
    );
    final first = targets(atl), second = targets(pdk);
    for (final ids in [first,second]) {
      expect(ids.take(5), ['KDLS','KLMT','KFTY','KRDM','KBDN']);
      expect(ids.toSet().length,305);
    }
    expect(first[5],'KATL');
    expect(second[5],'KPDK');
    final calls = <List<String>>[];
    final gate = Completer<http.Response>();
    final store = StationStore((uri) async {
      calls.add(_ids(uri));
      if (calls.length == 1) return gate.future;
      return http.Response('',204);
    }, wait: (_) async {});
    addTearDown(store.dispose);
    final a = store.refresh(first,viewport:true,priority:first.take(3));
    final b = store.refresh(second,viewport:true,priority:second.take(3));
    gate.complete(http.Response('',204));
    await Future.wait([a,b]);
    final initial = first.take(50).toSet();
    expect(calls.expand((ids) => ids), [...initial,...second.where((id) => !initial.contains(id))]);
    expect(store.mapTargets,second.toSet());
    expect(store.scope.removed, first.toSet().difference(second.toSet()).length);
    expect(calls.every((ids) => ids.length <= 50),isTrue);
    print('IV3E Atlanta: ${store.scope}, ${calls.length} calls');
  });

  test('a warning leaving the viewport does not count as a recovery', () async {
    var calls = 0;
    final store = StationStore((uri) async => http.Response('',++calls == 1 ? 400 : 204),
        wait: (_) async {}, clock: () => _now);
    addTearDown(store.dispose);
    await store.refresh(['KATL'],viewport:true);
    expect(store.warning(store.mapTargets),'Failed stations: 1');
    await store.refresh(['KPDK'],viewport:true);
    expect(store.warning(store.mapTargets),isNull);
    expect(store.failed('KATL'),isTrue);
    expect(store.scope,(targets:1,added:1,removed:1,unresolved:1,deferred:0));
    await store.refresh(['KATL'],viewport:true);
    expect(calls,2);
    expect(store.warning(store.mapTargets),'Failed stations: 1');
    await store.refresh(['KATL'],force:true,viewport:true);
    expect(calls,3);
    expect(store.failed('KATL'),isFalse);
    expect(store.missing('KATL'),'No report returned');
  });

  test('cooldown deferrals leaving scope are counted without a retry', () async {
    var calls = 0;
    final store = StationStore((uri) async {
      calls++;
      return http.Response('',429,headers:{'retry-after':'120'});
    }, clock:() => _now);
    addTearDown(store.dispose);
    final ids = List.generate(60,_id);
    await store.refresh(ids,viewport:true);
    expect(store.scope.deferred,10);
    await store.refresh([ids.first],viewport:true,force:true);
    expect(store.scope.removed,59);
    expect(store.scope.unresolved,59);
    expect(store.scope.deferred,1);
    expect(store.attempted(ids.last),isFalse);
    expect(store.failed(ids.first),isTrue);
    expect(calls,1);
  });

  test('route edits and undo recompute only the mapped finite segments', () {
    const a = LatLng(35,-81), b = LatLng(37,-80), c = LatLng(35,-79);
    const stations = [
      (id:'KAAA',pos:LatLng(35,-80)),
      (id:'KBBB',pos:LatLng(36,-80.5)),
      (id:'KCCC',pos:LatLng(36,-79.5)),
    ];
    expect(corridorStations([a,c],stations),['KAAA']);
    expect(corridorStations([a,b,c],stations),['KBBB','KCCC']);
    expect(corridorStations([a,c,b],stations),['KAAA','KCCC']);
    expect(corridorStations([a,c],stations),['KAAA']);
    expect(corridorStations([],stations),isEmpty);
  });

  test('airport visibility applies only to the local allowance', () {
    const hidden = Waypoint(id:'KAAA',name:'Private',city:'',isVor:false,
        pos:LatLng(35,-80),airportType:AirportType.privateUse);
    const shown = Waypoint(id:'KBBB',name:'Public',city:'',isVor:false,
        pos:LatLng(35,-80),airportType:AirportType.publicPaved);
    final local = localWeatherStations([hidden,shown],visibility:AirportVisibility.defaults());
    expect(local.single.id,shown.id);
    expect(localWeatherStations([hidden,shown],routeOnly:true),isEmpty);
    expect(weatherTargets(route:[],corridor:['KAAA'],local:local,
        center:shown.pos, visible:(_) => true,limit:1),['KAAA','KBBB']);
  });

  test('malformed national coordinates trigger a limited fallback', () {
    for (final entry in [null, [], ['bad',2], [91,1], [35,double.nan]]) {
      expect(weatherStationIndex({'KATL':[33,-84], 'KPDK':entry}),isEmpty);
    }
  });

  test('hidden Oregon route restores against national catalog and refreshes from scratch', () async {
    final manifest = jsonDecode(File('assets/data/manifest.json').readAsStringSync());
    final index = Map<String,String>.from(manifest['stateById']);
    final packs = [for (final p in manifest['packs']) RegionPack.fromJson(p)];
    final stations = weatherStationIndex(manifest['weatherStations']);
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
    final snapshot = RouteSnapshot(savedAt:_now,waypointIds:['KDLS','KLMT'],
        ktas:120,gph:12,totalNm:distNm(points.first.pos,points.last.pos),
        totalFuel:null,wxByStation:{
          'KDLS':StationWeather(stationId:'KDLS',obsTime:_now,rawOb:'SAVED',fltCat:'IFR'),
        });
    await original.save(points, snapshot);
    final restored = await open().load(resolve);
    expect(restored.snapshot!.wxByStation['KDLS']!.fltCat,'IFR');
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
      store.pause(true);
      final before = packsSent.length;
      await store.refresh(targets,viewport:true);
      expect(packsSent.length,before);
      expect(store['KDLS'],isNull);
      store.pause(false);
      expect(store['KBDN'],isNull);
      expect(store.attempted('KRDM'),isFalse);
      expect(await store.refresh(targets,viewport:true),0);
      expect(store['KDLS']!.fltCat,'VFR');
      expect(restored.snapshot!.wxByStation['KDLS']!.fltCat,'IFR');
      for (final id in ['KBDN','KRDM']) {
        expect(store[id]!.freshnessAt(_now),WxFreshness.current);
        expect(store[id]!.stationId,id);
      }
    }
    expect(packsSent.expand((s) => s).where((s) => s == 'KBDN').length,2);
    print('IV3E hidden OR: ${corridor.length} stations, two fresh sessions');
  });
}
